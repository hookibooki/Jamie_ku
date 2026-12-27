import { parseActionParameters } from "../shared/action-schemas";
import { randomUUID } from "node:crypto";
import type { Connection } from "../shared/contracts";
import {
  parameters,
  updateParameters,
  WorkflowDocumentSchema,
  type WorkflowDraft,
  type WorkflowDocument,
  type ImportProposal,
  type ChangePlan,
} from "../shared/workflow";
import {
  canonical,
  validateWorkflow,
  workflowDiff,
} from "../shared/workflow-logic";
import { hash, WorkbenchError } from "./security";
import { readDocument, saveDocument } from "./files";
import { gitStatus } from "./git";
import { Store } from "./store";
import { Dolphin332, type Scheduler } from "./platforms/dolphin";
import { DemoScheduler } from "./platforms/demo";
import { PlatformError } from "./platforms/http";
export const digest = (value: unknown) => hash(canonical(value));
export function connectionFingerprint(c: Connection) {
  const { hasSecret, ...publicFields } = c;
  return digest(publicFields);
}
export function mergePreserved(
  previous: WorkflowDocument,
  next: WorkflowDocument,
): WorkflowDocument {
  const old = new Map(
    previous.taskDefinitionList.map((t) => [String(t.code), t]),
  );
  const tasks = next.taskDefinitionList.map((t) => {
    const before = old.get(String(t.code));
    if (!before) return t;
    if (before.taskType !== "SQL") {
      if (canonical(t) !== canonical(before))
        throw new WorkbenchError(
          "READONLY_TASK",
          "未知或未适配节点只能查看，不能修改其字段",
        );
      return before;
    }
    const combined = { ...before, ...t };
    return {
      ...combined,
      taskParams:
        typeof before.taskParams === "string"
          ? JSON.stringify({ ...parameters(before), ...parameters(t) })
          : { ...parameters(before), ...parameters(t) },
    };
  });
  return {
    ...previous,
    ...next,
    workflowDefinition: {
      ...previous.workflowDefinition,
      ...next.workflowDefinition,
    },
    taskDefinitionList: tasks,
  };
}
export class WorkflowService {
  locks = new Set<string>();
  constructor(
    public store: Store,
    private decrypt: (id: string) => string,
    private customFactory?: (c: Connection) => Scheduler,
  ) {
    store.recoverPlans();
  }
  connection(id: string) {
    const c = this.store.connections().find((c) => c.id === id);
    if (!c) throw new WorkbenchError("CONNECTION_MISSING", "连接配置不存在");
    return c;
  }
  adapter(id: string): Scheduler {
    const c = this.connection(id);
    if (c.kind !== "dolphinscheduler")
      throw new WorkbenchError(
        "ADAPTER_UNIMPLEMENTED",
        "该连接没有海豚工作流适配器",
      );
    return (
      this.customFactory?.(c) ??
      (c.mode === "simulation"
        ? new DemoScheduler(c, this.store)
        : new Dolphin332(c, this.decrypt(id)))
    );
  }
  async inspect(
    id: string,
    projectCode?: string,
    workflowCode?: string,
    refreshPermission = false,
  ) {
    const previous = this.store.get<any>("platform_evidence", id);
    const fingerprint = connectionFingerprint(this.connection(id));
    const value = await this.adapter(id).inspect();
    if (projectCode && workflowCode) {
      const resource = await this.adapter(id).read(projectCode, workflowCode);
      const scope = `${id}/${projectCode}/${workflowCode}`;
      value.capabilities = value.capabilities.map((cap) => ({
        ...cap,
        permission:
          cap.operation === "read"
            ? {
                state: "allowed",
                scope,
                basis: "当前身份实际读到此资源定义；不推断写权限",
                probedAt: value.at,
              }
            : { ...cap.permission, scope },
        availability:
          (cap.operation === "save" &&
            resource.workflowDefinition.releaseState === "ONLINE") ||
          (cap.operation === "run" &&
            resource.workflowDefinition.releaseState !== "ONLINE")
            ? "temporarily-unavailable"
            : cap.availability,
        reason:
          cap.operation === "save" &&
          resource.workflowDefinition.releaseState === "ONLINE"
            ? "当前资源已发布，需单独审批下线后再修改"
            : cap.operation === "run" &&
                resource.workflowDefinition.releaseState !== "ONLINE"
              ? "当前资源未发布，需先单独审批发布"
              : cap.reason,
      }));
    }
    if (
      !refreshPermission &&
      previous?.denial?.fingerprint === fingerprint &&
      projectCode === previous.denial.scope.projectCode &&
      workflowCode === previous.denial.scope.workflowCode
    ) {
      value.capabilities = value.capabilities.map((cap) =>
        cap.operation === previous.denial.action
          ? {
              ...cap,
              permission: {
                state: "denied",
                scope: `${id}/${projectCode}/${workflowCode}`,
                basis: "此资源上服务端明确拒绝；其他资源不据此推断",
                probedAt: previous.denial.at,
              },
            }
          : cap,
      );
    }
    this.store.put("platform_evidence", id, {
      ...value,
      fingerprint,
      denial:
        !refreshPermission && previous?.denial?.fingerprint === fingerprint
          ? previous.denial
          : undefined,
    });
    return value;
  }
  draft(id: string) {
    const d = this.store.get<WorkflowDraft>("workflow_drafts", id);
    if (!d) throw new WorkbenchError("DRAFT_MISSING", "工作流草稿不存在");
    return d;
  }
  async open(
    localProjectId: string,
    connectionId: string,
    projectCode: string,
    workflowCode: string | null,
    name: string,
  ) {
    this.store.project(localProjectId);
    const c = this.connection(connectionId);
    const evidence = await this.inspect(connectionId);
    if (
      !evidence.projects.some((p: { code: string }) => p.code === projectCode)
    )
      throw new WorkbenchError(
        "PROJECT_UNVERIFIED",
        "目标平台项目未出现在当前身份可访问列表",
      );
    const existing = this.store
      .workflows(localProjectId)
      .find(
        (d) =>
          workflowCode !== null &&
          d.context.connectionId === connectionId &&
          d.context.projectCode === projectCode &&
          d.context.workflowCode === workflowCode,
      );
    if (existing) return existing;
    const baseline = workflowCode
      ? await this.adapter(connectionId).read(projectCode, workflowCode)
      : null;
    const id = randomUUID();
    const document = baseline ?? {
      workflowDefinition: {
        name,
        description: "",
        version: 0,
        releaseState: "OFFLINE",
        globalParams: [],
        locations: "[]",
        timeout: 0,
        executionType: "PARALLEL",
      },
      taskDefinitionList: [],
      workflowTaskRelationList: [],
    };
    const draft: WorkflowDraft = {
      context: {
        localProjectId,
        connectionId,
        environmentId: c.environment,
        projectCode,
        workflowCode,
        version: Number(baseline?.workflowDefinition.version ?? 0),
        draftId: id,
      },
      document: structuredClone(document),
      baseline: structuredClone(baseline),
      baselineHash: baseline ? digest(baseline) : null,
      revision: 0,
      name: String(document.workflowDefinition.name),
      bindings: {},
      updatedAt: new Date().toISOString(),
    };
    this.store.putWorkflow(draft);
    return draft;
  }
  update(id: string, expectedRevision: number, document: WorkflowDocument) {
    const draft = this.draft(id);
    if (expectedRevision !== draft.revision)
      throw new WorkbenchError(
        "DRAFT_CONFLICT",
        "草稿已被其他操作修改，请重新读取比较",
      );
    if (JSON.stringify(document).length > 2_000_000)
      throw new WorkbenchError("DOCUMENT_LIMIT", "工作流定义超过 2 MB");
    draft.document = mergePreserved(
      draft.document,
      WorkflowDocumentSchema.parse(document),
    );
    draft.name = String(draft.document.workflowDefinition.name);
    draft.revision++;
    draft.updatedAt = new Date().toISOString();
    this.store.putWorkflow(draft);
    return draft;
  }
  async import(
    id: string,
    nodeCode: string,
    path: string,
    source: "disk" | "buffer",
    content: string | undefined,
    mode: "once" | "binding",
  ) {
    const draft = this.draft(id);
    const task = draft.document.taskDefinitionList.find(
      (t) => String(t.code) === nodeCode,
    );
    if (task?.taskType !== "SQL")
      throw new WorkbenchError(
        "TASK_TYPE_MISMATCH",
        "只能将 .sql 文件拖入已适配的 SQL 节点",
      );
    if (!path.toLowerCase().endsWith(".sql"))
      throw new WorkbenchError(
        "FILE_TYPE_MISMATCH",
        "此区域仅接受 SQL 文件，不会把 Python/Shell 当成 SQL",
      );
    const project = this.store.project(draft.context.localProjectId);
    const doc = await readDocument(project.root, path);
    if (source === "buffer" && content === undefined)
      throw new WorkbenchError(
        "BUFFER_REQUIRED",
        "选择编辑缓冲区时必须提供明确内容快照",
      );
    const replacement = source === "disk" ? doc.content : content!;
    const original = String(parameters(task).sql ?? "");
    const repository = await gitStatus(project.root);
    const proposal: ImportProposal = {
      id: randomUUID(),
      draftId: id,
      nodeCode,
      nodeHash: hash(original),
      revision: draft.revision,
      original,
      replacement,
      source: {
        localProjectId: project.id,
        repositoryIdentity: repository.identity ?? null,
        path,
        source,
        sourceHash: source === "disk" ? doc.hash : hash(replacement),
        contentHash: hash(replacement),
        nodeHash: hash(replacement),
        nodeBaselineVersion: draft.context.version,
        acceptedAt: new Date().toISOString(),
        mode,
      },
      identical: original === replacement,
      emptyWarning: !replacement.trim() && !!original.trim(),
      added: 0,
      removed: 0,
    };
    this.store.put("import_proposals", proposal.id, proposal);
    return proposal;
  }
  accept(proposalId: string, allowEmpty: boolean) {
    const proposal = this.store.get<ImportProposal>(
      "import_proposals",
      proposalId,
    );
    if (!proposal)
      throw new WorkbenchError("PROPOSAL_MISSING", "差异快照不存在");
    const draft = this.draft(proposal.draftId);
    const task = draft.document.taskDefinitionList.find(
      (t) => String(t.code) === proposal.nodeCode,
    );
    if (
      draft.revision !== proposal.revision ||
      !task ||
      hash(String(parameters(task).sql ?? "")) !== proposal.nodeHash
    )
      throw new WorkbenchError(
        "IMPORT_CONFLICT",
        "确认前节点或草稿已修改，必须重新比较",
      );
    if (proposal.emptyWarning && !allowEmpty)
      throw new WorkbenchError(
        "EMPTY_CONFIRM_REQUIRED",
        "空文件将覆盖非空 SQL，需要额外确认",
      );
    draft.document.taskDefinitionList = draft.document.taskDefinitionList.map(
      (t) =>
        String(t.code) === proposal.nodeCode
          ? updateParameters(t, { sql: proposal.replacement })
          : t,
    );
    draft.bindings[proposal.nodeCode] = proposal.source;
    draft.revision++;
    draft.updatedAt = new Date().toISOString();
    this.store.putWorkflow(draft);
    this.store.log(
      draft.context.localProjectId,
      "SQL 快照接受",
      `${draft.name}/${task.name}`,
      "仅本地草稿",
      `来源 ${proposal.source.source} ${proposal.source.path} SHA-256 ${proposal.source.sourceHash}；未写平台/源文件/ Git`,
    );
    return draft;
  }
  async runtime(id: string, instanceId?: number, taskId?: number) {
    const d = this.draft(id);
    if (!d.context.workflowCode)
      return {
        schedules: [],
        instances: [],
        tasks: [],
        logs: "本地草稿尚未创建远程资源",
        mode: this.adapter(d.context.connectionId).mode,
      };
    return this.adapter(d.context.connectionId).runtime(
      d.context.projectCode,
      d.context.workflowCode,
      instanceId,
      taskId,
    );
  }
  async prepare(id: string, action: string, params: any) {
    params = parseActionParameters(action, params);
    const draft = this.draft(id);
    const c = this.connection(draft.context.connectionId);
    if (c.environment !== draft.context.environmentId)
      throw new WorkbenchError(
        "ENVIRONMENT_CHANGED",
        "连接环境已变化；旧标签不能保存到新环境，请重新打开",
      );
    const adapter = this.adapter(c.id);
    const inspection = await this.inspect(c.id);
    const latest = draft.context.workflowCode
      ? await adapter.read(
          draft.context.projectCode,
          draft.context.workflowCode,
        )
      : null;
    if (latest && digest(latest) !== draft.baselineHash)
      throw new WorkbenchError(
        "REMOTE_CONFLICT",
        "远程基线已变化；旧审批失效。请读取远程比较并显式解决冲突",
      );
    if (action === "save") {
      const errors = validateWorkflow(draft.document).filter(
        (i) => i.level === "error",
      );
      if (errors.length)
        throw new WorkbenchError(
          "VALIDATION_FAILED",
          errors.map((e) => e.target + "：" + e.message).join("；"),
        );
      if (latest?.workflowDefinition.releaseState === "ONLINE")
        throw new WorkbenchError(
          "OFFLINE_REQUIRED",
          "工作流当前已发布；请单独预览并确认下线后再保存",
        );
      const editable = new Set(
        inspection.taskTypes.filter((t) => t.editable).map((t) => t.type),
      );
      if (
        draft.document.taskDefinitionList.some(
          (t) => Number(t.code) < 0 && !editable.has(String(t.taskType)),
        )
      )
        throw new WorkbenchError(
          "TASK_UNAVAILABLE",
          "新建节点不在当前平台插件与本机适配器交集中",
        );
    } else {
      if (!latest)
        throw new WorkbenchError("REMOTE_NOT_CREATED", "先审批创建远程工作流");
      if (
        !["offline", "stop"].includes(action) &&
        workflowDiff(draft.baseline, draft.document).length
      )
        throw new WorkbenchError(
          "UNSAVED_WORKFLOW",
          "工作流仍有本地变化，先保存并读回后再进行独立平台操作",
        );
    }
    let runtime: any = null;
    if (action.startsWith("schedule") || action === "stop" || action === "run")
      runtime = await adapter.runtime(
        draft.context.projectCode,
        draft.context.workflowCode!,
      );
    if (action === "schedule-save") {
      validateSchedule(params);
      if (adapter.previewSchedule)
        await adapter.previewSchedule(draft.context.projectCode, params);
    }
    if (
      ["schedule-enable", "schedule-disable"].includes(action) &&
      !runtime.schedules.some((s: any) => s.id === params.id)
    )
      throw new WorkbenchError("SCHEDULE_MISSING", "指定定时不属于当前工作流");
    if (
      action === "run" &&
      latest?.workflowDefinition.releaseState !== "ONLINE"
    )
      throw new WorkbenchError(
        "PUBLISH_REQUIRED",
        "手动运行前需单独发布工作流",
      );
    if (
      action === "stop" &&
      !runtime.instances.some((i: any) => i.id === params.instanceId)
    )
      throw new WorkbenchError("INSTANCE_MISSING", "运行实例不属于当前工作流");
    const plan: ChangePlan = {
      id: randomUUID(),
      kind: "workflow",
      action: action === "save" && !latest ? "create" : action,
      context: { ...draft.context },
      revision: draft.revision,
      artifactHash: digest(draft.document),
      baselineHash: latest ? digest(latest) : null,
      connectionFingerprint: connectionFingerprint(c),
      payload: {
        target: {
          connectionId: c.id,
          name: c.name,
          address: c.address,
          environment: c.environment,
        },
        document: structuredClone(draft.document),
        parameters: params,
        mode: adapter.mode,
        scheduleBaseline: runtime?.schedules ?? null,
      },
      diff:
        action === "save" ? workflowDiff(draft.baseline, draft.document) : [],
      warnings: [
        "冻结目标由此标签上下文决定；顶部选择不会改变本计划",
        "写权限未知，服务端最终授权；无条件写入 API 存在并发覆盖窗口",
        "现有节点/资源可能被其他工作流引用；尚未全量核对共享影响，不能断言只影响当前图",
        ...(action !== "save"
          ? [
              "此动作不会保存或执行尚未保存的本地 SQL 草稿；仅操作当前远程定义/实例",
            ]
          : []),
        ...(adapter.mode === "simulation"
          ? ["全部为模拟操作，不连接真实海豚/Worker"]
          : []),
        ...(action === "run"
          ? ["此动作会由海豚 Worker 实际执行 SQL；本机试运行可能导致重复写入"]
          : []),
      ],
      status: "preview",
      createdAt: new Date().toISOString(),
    };
    this.store.putPlan(plan, draft.context.localProjectId);
    return plan;
  }
  async execute(
    id: string,
    artifactHash: string,
    other?: (p: ChangePlan) => Promise<unknown>,
  ) {
    const plan = this.store.get<ChangePlan>("plans", id);
    if (!plan || plan.status !== "preview")
      throw new WorkbenchError(
        "PLAN_NOT_EXECUTABLE",
        "计划不存在、已执行、未知或失效；不会自动重试",
      );
    if (plan.artifactHash !== artifactHash)
      throw new WorkbenchError("APPROVAL_MISMATCH", "审批制品哈希不匹配");
    const projectId = String(
      plan.context.localProjectId ?? plan.context.projectId,
    );
    const key =
      plan.kind === "workflow"
        ? `${plan.context.connectionId}/${plan.context.projectCode}/${plan.context.workflowCode ?? plan.context.draftId}`
        : String(plan.context.connectionId ?? projectId);
    if (this.locks.has(key))
      throw new WorkbenchError("BUSY", "相同目标有执行正在进行");
    this.locks.add(key);
    plan.approval = {
      planId: plan.id,
      scopeHash: digest({
        kind: plan.kind,
        action: plan.action,
        context: plan.context,
        payload: plan.payload,
        artifactHash: plan.artifactHash,
        baselineHash: plan.baselineHash,
        connectionFingerprint: plan.connectionFingerprint,
      }),
      confirmedAt: new Date().toISOString(),
      source: "explicit-confirmation-request",
    };
    let remoteAccepted = false;
    try {
      if (plan.kind === "workflow") {
        const draft = this.draft(String(plan.context.draftId));
        const c = this.connection(String(plan.context.connectionId));
        if (
          draft.revision !== plan.revision ||
          digest(draft.document) !== plan.artifactHash ||
          canonical(draft.context) !== canonical(plan.context) ||
          connectionFingerprint(c) !== plan.connectionFingerprint ||
          c.environment !== draft.context.environmentId
        )
          throw new WorkbenchError(
            "APPROVAL_INVALIDATED",
            "草稿、参数、连接或环境已变化，需重新审批",
          );
        const adapter = this.adapter(c.id);
        const latest = draft.context.workflowCode
          ? await adapter.read(
              draft.context.projectCode,
              draft.context.workflowCode,
            )
          : null;
        if ((latest ? digest(latest) : null) !== plan.baselineHash)
          throw new WorkbenchError(
            "REMOTE_CONFLICT",
            "执行前远程已变化，原审批失效",
          );
        if (plan.payload.scheduleBaseline) {
          const rt = await adapter.runtime(
            draft.context.projectCode,
            draft.context.workflowCode!,
          );
          if (digest(rt.schedules) !== digest(plan.payload.scheduleBaseline))
            throw new WorkbenchError(
              "REMOTE_CONFLICT",
              "定时规则在审批后已变化",
            );
        }
        plan.status = "running";
        this.store.putPlan(plan, projectId);
        this.store.checkpoint(
          plan.id,
          adapter.mode,
          plan.action,
          "running",
          "具体冻结计划已由用户确认；先记检查点再提交",
        );
        let code = draft.context.workflowCode;
        let result: any;
        if (plan.action === "save" || plan.action === "create") {
          code = await adapter.save(
            draft.context.projectCode,
            plan.payload.document,
            code,
            (mapping) => {
              for (const [oldCode, newCode] of Object.entries(mapping)) {
                if (draft.bindings[oldCode]) {
                  draft.bindings[String(newCode)] = draft.bindings[oldCode];
                  delete draft.bindings[oldCode];
                }
              }
              this.store.checkpoint(
                plan.id,
                adapter.mode,
                "分配新节点标识",
                "accepted",
                "服务端 code 映射；复制节点不复用原标识",
                mapping,
              );
            },
          );
          result = { workflowCode: code };
          remoteAccepted = true;
          this.store.checkpoint(
            plan.id,
            adapter.mode,
            plan.action,
            "accepted",
            "平台已响应，尚未完成读回核对",
            result,
          );
          const readback = await adapter.read(draft.context.projectCode, code);
          verifyReadback(plan.payload.document, readback);
          draft.document = readback;
          draft.baseline = structuredClone(readback);
          draft.baselineHash = digest(readback);
          draft.context.workflowCode = code;
          draft.context.version = Number(readback.workflowDefinition.version);
          draft.revision++;
          draft.remoteSavedAt = new Date().toISOString();
          this.store.putWorkflow(draft);
        } else {
          result = await adapter.action(
            draft.context.projectCode,
            code!,
            plan.action,
            plan.payload.parameters,
          );
          remoteAccepted = true;
          this.store.checkpoint(
            plan.id,
            adapter.mode,
            plan.action,
            "accepted",
            "API 已受理；运行受理不代表运行成功/业务验证",
            result,
          );
          const readback = await adapter.read(draft.context.projectCode, code!);
          if (
            ["publish", "offline"].includes(plan.action) &&
            readback.workflowDefinition.releaseState !==
              (plan.action === "publish" ? "ONLINE" : "OFFLINE")
          )
            throw new PlatformError(
              "REMOTE_UNKNOWN",
              "发布状态读回不一致",
              true,
            );
          if (plan.action.startsWith("schedule")) {
            const rt = await adapter.runtime(draft.context.projectCode, code!);
            verifySchedule(plan, rt.schedules);
            result = { response: result, schedules: rt.schedules };
          }
          if (plan.action === "stop") {
            const rt = await adapter.runtime(draft.context.projectCode, code!);
            result = {
              response: result,
              instance: rt.instances.find(
                (i: any) => i.id === plan.payload.parameters.instanceId,
              ),
              note: "停止请求已受理；服务端终止需按实例状态核对",
            };
          }
          const keepLocal =
            ["offline", "stop"].includes(plan.action) &&
            workflowDiff(draft.baseline, draft.document).length > 0;
          draft.document = keepLocal
            ? {
                ...draft.document,
                workflowDefinition: {
                  ...draft.document.workflowDefinition,
                  releaseState: readback.workflowDefinition.releaseState,
                  version: readback.workflowDefinition.version,
                },
              }
            : readback;
          draft.baseline = structuredClone(readback);
          draft.baselineHash = digest(readback);
          draft.context.version = Number(readback.workflowDefinition.version);
          draft.revision++;
          this.store.putWorkflow(draft);
        }
        plan.result = {
          ...(result && typeof result === "object"
            ? result
            : { response: result }),
          mode: adapter.mode,
          note:
            plan.action === "run"
              ? "运行请求已受理，实例状态和业务验证独立核对"
              : "已读回对应定义/状态；不代表 Git 已归档",
        };
        plan.status =
          plan.action === "run" || plan.action === "stop"
            ? "accepted"
            : "success";
      } else {
        plan.status = "running";
        this.store.putPlan(plan, projectId);
        this.store.checkpoint(
          plan.id,
          "real",
          plan.action,
          "running",
          "冻结计划已确认",
        );
        plan.result = await other!(plan);
        plan.status =
          (plan.result as any)?.status === "unknown"
            ? "unknown"
            : (plan.result as any)?.status === "failed"
              ? "failed"
              : "success";
      }
    } catch (error) {
      const known = error as WorkbenchError;
      const submitted = plan.status === "running";
      plan.status =
        remoteAccepted ||
        known.code === "REMOTE_UNKNOWN" ||
        (submitted && !(error instanceof WorkbenchError))
          ? "unknown"
          : submitted
            ? "failed"
            : "invalidated";
      plan.result = {
        code: known.code ?? "OPERATION_FAILED",
        message:
          error instanceof WorkbenchError
            ? error.message
            : "操作未确认；未回传原始错误内容",
      };
      if (known.code === "PERMISSION_DENIED") {
        const connectionId = String(plan.context.connectionId),
          previous = this.store.get<any>("platform_evidence", connectionId);
        this.store.put("platform_evidence", connectionId, {
          ...previous,
          denial: {
            scope: plan.context,
            action: plan.action,
            fingerprint: plan.connectionFingerprint,
            at: new Date().toISOString(),
          },
        });
      }
    } finally {
      const persisted = structuredClone(plan);
      if (persisted.kind === "database" && persisted.result) {
        const r = persisted.result as any;
        for (const key of ["results", "verification"])
          if (Array.isArray(r[key]))
            r[key] = r[key].map(({ rows, ...summary }: any) => ({
              ...summary,
              displayedRows: rows?.length ?? 0,
              rowsPersisted: false,
            }));
      }
      this.store.putPlan(persisted, projectId);
      this.store.checkpoint(
        plan.id,
        plan.payload.mode ?? "real",
        plan.action,
        plan.status,
        JSON.stringify(persisted.result ?? {}).slice(0, 4000),
      );
      this.store.log(
        projectId,
        "冻结计划 " + plan.action,
        JSON.stringify(plan.context),
        plan.status,
        `SHA-256 ${plan.artifactHash}；${plan.payload.mode ?? "real"}`,
      );
      this.locks.delete(key);
    }
    return plan;
  }
  async writeback(draftId: string, nodeCode: string) {
    const d = this.draft(draftId),
      binding = d.bindings[nodeCode];
    if (!binding)
      throw new WorkbenchError("BINDING_MISSING", "此节点没有文件来源");
    const task = d.document.taskDefinitionList.find(
      (t) => String(t.code) === nodeCode,
    )!;
    const project = this.store.project(d.context.localProjectId),
      file = await readDocument(project.root, binding.path);
    const replacement = String(parameters(task).sql ?? "");
    const plan: ChangePlan = {
      id: randomUUID(),
      kind: "writeback",
      action: "writeback",
      context: { ...d.context, nodeCode, path: binding.path },
      revision: d.revision,
      artifactHash: hash(replacement),
      baselineHash: file.hash,
      connectionFingerprint: connectionFingerprint(
        this.connection(d.context.connectionId),
      ),
      payload: {
        content: replacement,
        original: file.content,
        bom: file.bom,
        mode: "real",
        impacts: this.store.workflows(project.id).flatMap((w) =>
          Object.entries(w.bindings)
            .filter(([, b]) => b.path === binding.path)
            .map(([nodeCode]) => ({
              draftId: w.context.draftId,
              workflow: w.name,
              nodeCode,
              environment: w.context.environmentId,
              projectCode: w.context.projectCode,
            })),
        ),
      },
      diff: [
        {
          category: "script",
          target: binding.path,
          before: file.content,
          after: replacement,
        },
      ],
      warnings: [
        "仅写回本地文件；不保存平台、不提交 Git；此文件可能被多个节点引用",
      ],
      status: "preview",
      createdAt: new Date().toISOString(),
    };
    this.store.putPlan(plan, project.id);
    return plan;
  }
  async reconcile(id: string) {
    const plan = this.store.get<ChangePlan>("plans", id);
    if (!plan) throw new WorkbenchError("PLAN_MISSING", "计划不存在");
    const projectId = String(
      plan.context.localProjectId ?? plan.context.projectId,
    );
    let observation: any;
    if (plan.kind === "workflow") {
      const c = this.connection(String(plan.context.connectionId));
      if (connectionFingerprint(c) !== plan.connectionFingerprint)
        throw new WorkbenchError(
          "CONNECTION_CHANGED",
          "连接身份已改变；不能用新连接替旧操作作核对",
        );
      const adapter = this.adapter(c.id),
        code = plan.context.workflowCode ?? (plan.result as any)?.workflowCode;
      if (!code)
        observation = {
          unknown: true,
          reason:
            "创建结果缺少可靠远程 code；请先读取平台工作流列表人工定位，禁止重复创建",
        };
      else {
        const remote = await adapter.read(
          String(plan.context.projectCode),
          String(code),
        );
        let contentMatches = false;
        try {
          verifyReadback(plan.payload.document, remote);
          contentMatches = true;
        } catch {}
        observation = {
          at: new Date().toISOString(),
          workflowCode: code,
          version: remote.workflowDefinition.version,
          remoteHash: digest(remote),
          contentMatches,
          releaseState: remote.workflowDefinition.releaseState,
          note: "读回只能证明当前内容/状态；不能仅凭内容相同确定由上次请求产生",
        };
        if (["run", "stop"].includes(plan.action)) {
          const runtime = await adapter.runtime(
            String(plan.context.projectCode),
            String(code),
          );
          observation.instances = runtime.instances.map((i: any) => ({
            id: i.id,
            state: i.state,
          }));
        }
      }
    } else
      observation = {
        unknown: true,
        reason:
          plan.kind === "database"
            ? "没有可靠服务端查询 ID；取消/超时仍未知。请在数据库端核对批次/计数，验证 SQL 需另开冻结计划"
            : "请打开 Git / SSH 面板读分支/提交状态；不自动 commit/push 或改本地文件",
      };
    plan.result = { ...(plan.result as any), reconciliation: observation };
    this.store.putPlan(plan, projectId);
    this.store.checkpoint(
      plan.id,
      plan.payload.mode ?? "real",
      "只读核对",
      "observed",
      JSON.stringify(observation).slice(0, 4000),
    );
    return plan;
  }
  async performWriteback(plan: ChangePlan) {
    const draft = this.draft(String(plan.context.draftId));
    if (draft.revision !== plan.revision)
      throw new WorkbenchError("APPROVAL_INVALIDATED", "节点在审批后变化");
    const p = this.store.project(draft.context.localProjectId);
    const doc = await saveDocument(
      p.root,
      String(plan.context.path),
      plan.payload.content,
      plan.baselineHash,
      plan.payload.bom,
    );
    const binding = draft.bindings[String(plan.context.nodeCode)];
    if (binding) {
      binding.sourceHash = doc.hash;
      binding.contentHash = hash(doc.content);
      binding.nodeHash = hash(plan.payload.content);
      binding.source = "disk";
      binding.acceptedAt = new Date().toISOString();
      draft.revision++;
      this.store.putWorkflow(draft);
    }
    return { path: doc.path, hash: doc.hash };
  }
}
export function validateSchedule(s: any) {
  if (!/^\S+(\s+\S+){5,6}$/.test(s.crontab ?? ""))
    throw new WorkbenchError(
      "INVALID_CRON",
      "使用 Quartz 6/7 字段表达式；最终语义由海豚校验",
    );
  if (
    !/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$/.test(s.startTime ?? "") ||
    !/^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d$/.test(s.endTime ?? "") ||
    s.endTime <= s.startTime
  )
    throw new WorkbenchError(
      "INVALID_SCHEDULE",
      "开始/结束需为 yyyy-MM-dd HH:mm:ss，且结束晚于开始",
    );
  try {
    new Intl.DateTimeFormat("en", { timeZone: s.timezoneId }).format();
  } catch {
    throw new WorkbenchError(
      "INVALID_TIMEZONE",
      "需明确有效 IANA 时区，不能默认电脑时区",
    );
  }
  const end = new Date(s.endTime.replace(" ", "T") + "Z");
  if (end.getTime() < Date.now() - 86400000)
    throw new WorkbenchError(
      "EXPIRED_SCHEDULE",
      "规则结束时间已过期（保守 UTC 粗查；需平台语义核验）",
    );
}
export function verifyReadback(
  expected: WorkflowDocument,
  actual: WorkflowDocument,
) {
  if (
    expected.workflowDefinition.name !== actual.workflowDefinition.name ||
    expected.taskDefinitionList.length !== actual.taskDefinitionList.length
  )
    throw new PlatformError(
      "REMOTE_UNKNOWN",
      "工作流名称或节点数量读回不一致",
      true,
    );
  const byName = new Map(actual.taskDefinitionList.map((t) => [t.name, t]));
  for (const task of expected.taskDefinitionList) {
    const found = byName.get(task.name);
    if (!found || task.taskType !== found.taskType)
      throw new PlatformError("REMOTE_UNKNOWN", "任务类型读回不一致", true);
    if (canonical(parameters(task)) !== canonical(parameters(found)))
      throw new PlatformError(
        "REMOTE_UNKNOWN",
        "任务脚本/参数读回不一致；服务端可能做了转换，需人工核对",
        true,
      );
    const generated = new Set([
      "id",
      "code",
      "version",
      "createTime",
      "updateTime",
      "userId",
      "userName",
      "projectCode",
      "projectName",
      "taskParamList",
      "taskParamMap",
    ]);
    for (const [key, value] of Object.entries(task))
      if (
        !generated.has(key) &&
        key !== "taskParams" &&
        canonical(found[key]) !== canonical(value)
      )
        throw new PlatformError(
          "REMOTE_UNKNOWN",
          `任务配置 ${key} 读回不一致；不标保存验证通过`,
          true,
        );
  }
  const names = (doc: WorkflowDocument) => {
    const m = new Map(
      doc.taskDefinitionList.map((t) => [String(t.code), t.name]),
    );
    return doc.workflowTaskRelationList
      .filter((r) => String(r.preTaskCode) !== "0")
      .map((r) => [m.get(String(r.preTaskCode)), m.get(String(r.postTaskCode))])
      .sort();
  };
  if (canonical(names(expected)) !== canonical(names(actual)))
    throw new PlatformError("REMOTE_UNKNOWN", "执行依赖读回不一致", true);
}
function verifySchedule(plan: ChangePlan, schedules: any[]) {
  const p = plan.payload.parameters;
  const selected = schedules.find((s) =>
    p.id ? s.id === p.id : s.crontab === p.crontab,
  );
  if (!selected)
    throw new PlatformError("REMOTE_UNKNOWN", "定时规则未读回", true);
  if (plan.action === "schedule-save") {
    for (const k of ["crontab", "startTime", "endTime", "timezoneId"])
      if (String(selected[k]) !== String(p[k]))
        throw new PlatformError(
          "REMOTE_UNKNOWN",
          "定时规则字段读回不一致",
          true,
        );
  } else if (
    selected.releaseState !==
    (plan.action === "schedule-enable" ? "ONLINE" : "OFFLINE")
  )
    throw new PlatformError("REMOTE_UNKNOWN", "定时启停状态读回不一致", true);
}
