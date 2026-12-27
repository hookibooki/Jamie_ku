import { _electron as electron } from "@playwright/test";
import { mkdir, writeFile, readFile } from "node:fs/promises";
import { resolve, join } from "node:path";
import assert from "node:assert/strict";
const packaged = process.env.DWB_PACKAGED_EXE;
const resultDir = resolve(
  packaged ? "test-results/workflow-packaged" : "test-results/workflow",
);
await mkdir(resultDir, { recursive: true });
const data = resolve(`.local-data/workflow-desktop-${Date.now()}`);
const env = { ...process.env, DWB_DATA_DIR: data };
delete env.ELECTRON_RUN_AS_NODE;
let app, page;
const checks = [],
  errors = [];
async function launch() {
  app = await electron.launch({
    ...(packaged ? { executablePath: resolve(packaged) } : {}),
    args: packaged ? [`--user-data-dir=${data}`] : ["."],
    env,
    timeout: 45000,
  });
  page = await app.firstWindow();
  page.on("pageerror", (e) => errors.push(e.message));
  await page
    .getByRole("heading", { name: "让每一次修改，都有迹可循。" })
    .waitFor({ timeout: 30000 });
}
async function api(method, input) {
  const result = await page.evaluate(
    async ({ method, input }) => window.workbench[method](input),
    { method, input },
  );
  assert.equal(result.ok, true, JSON.stringify(result));
  return result.value;
}
async function drop() {
  await page.locator(".overlay").waitFor({ state: "detached" });
  const source = page.getByRole("button", {
    name: "每日订单.sql SQL",
    exact: false,
  });
  const target = page.locator(".sql-drop-zone");
  await target.scrollIntoViewIfNeeded();
  const a = await source.boundingBox(),
    b = await target.boundingBox();
  const pane = await page.locator(".node-properties").boundingBox();
  const left = Math.max(b.x, pane.x),
    top = Math.max(b.y, pane.y);
  const right = Math.min(b.x + b.width, pane.x + pane.width);
  const bottom = Math.min(b.y + b.height, pane.y + pane.height);
  // Follow a real multi-step pointer path into the visible part of the editor.
  // A single dragTo jump can miss Chromium's dragover after a modal closes.
  await page.mouse.move(a.x + 40, a.y + a.height / 2);
  await page.mouse.down();
  await page.mouse.move(a.x + 52, a.y + a.height / 2, { steps: 4 });
  await page.mouse.move((left + right) / 2, (top + bottom) / 2, { steps: 20 });
  await page.mouse.move((left + right) / 2 + 1, (top + bottom) / 2);
  await page.mouse.up();
  await page.getByRole("heading", { name: "选择 SQL 文件版本" }).waitFor();
}
async function frozen(action) {
  await page.getByRole("button", { name: action, exact: true }).click();
  const dialog = page
    .locator(".review-dialog")
    .filter({ hasText: "审批具体冻结计划" });
  await dialog.waitFor();
  await dialog.getByRole("checkbox").check();
  await dialog
    .getByRole("button", { name: "确认执行此冻结计划", exact: true })
    .click();
  await dialog.waitFor({ state: "detached", timeout: 15000 });
}
try {
  await launch();
  await page.getByRole("button", { name: "进入演示工作空间" }).click();
  await page.locator(".file-tab").filter({ hasText: "每日订单.sql" }).waitFor();
  const boot = await api("bootstrap", {}),
    project = boot.projects.find((p) => p.demo);
  const disk = await api("readFile", {
    projectId: project.id,
    path: "sql/每日订单.sql",
  });
  await page
    .locator(".monaco-editor .view-lines")
    .first()
    .click({ position: { x: 140, y: 12 } });
  await page.keyboard.press("Control+End");
  await page.keyboard.insertText("\n-- 未保存缓冲区版本");
  await page.getByRole("button", { name: "工作流画布", exact: true }).click();
  await page.getByLabel("平台项目", { exact: true }).selectOption("101");
  await page.getByLabel("已有远程工作流", { exact: true }).selectOption("1001");
  await page.getByRole("button", { name: "读取并打开", exact: true }).click();
  await page
    .locator(".react-flow__node")
    .filter({ hasText: "订单汇总 INSERT" })
    .click();
  const initial = (
    await api("workflowDrafts", { localProjectId: project.id })
  )[0];
  assert.equal(initial.context.projectCode, "101");
  checks.push("读取模拟平台项目/完整工作流，SQL 表单与 DAG 正确回填");
  await page.getByRole("button", { name: "sql", exact: true }).click();
  await drop();
  await page.getByRole("button", { name: "取消", exact: true }).click();
  assert.equal(
    (await api("workflowDrafts", { localProjectId: project.id }))[0].revision,
    initial.revision,
  );
  checks.push("从真实文件树拖 SQL，取消来源选择不改节点");
  await drop();
  await page.getByRole("button", { name: "使用磁盘版本", exact: true }).click();
  await page.locator(".import-dialog").waitFor();
  await page.getByRole("button", { name: "取消", exact: true }).click();
  assert.equal(
    (await api("workflowDrafts", { localProjectId: project.id }))[0].revision,
    initial.revision,
  );
  checks.push("逐行差异取消不改草稿或远程");
  await drop();
  await page
    .getByRole("button", { name: "使用当前编辑缓冲区（未保存）", exact: true })
    .click();
  await page.locator(".import-dialog .monaco-diff-editor").waitFor();
  await page.screenshot({ path: join(resultDir, "sql-drop-diff.png") });
  await page.locator(".import-dialog").focus();
  await page.keyboard.press("Tab");
  assert.equal(
    (await api("workflowDrafts", { localProjectId: project.id }))[0].revision,
    initial.revision,
  );
  checks.push("默认 Tab 仅焦点导航，不接受差异");
  await page.getByRole("checkbox", { name: /启用 Tab 接受/ }).check();
  await page.locator(".import-dialog").focus();
  await page.keyboard.press("Tab");
  await page.locator(".import-dialog").waitFor({ state: "detached" });
  const accepted = (
    await api("workflowDrafts", { localProjectId: project.id })
  )[0];
  assert(
    accepted.document.taskDefinitionList[0].taskParams.sql.includes(
      "未保存缓冲区版本",
    ),
  );
  assert.equal(accepted.bindings["201"].source, "buffer");
  assert.equal(
    await readFile(join(project.root, "sql/每日订单.sql"), "utf8"),
    disk.content,
  );
  assert.equal(
    (await api("plans", { localProjectId: project.id })).plans.length,
    0,
  );
  checks.push(
    "显式 Tab 接受只更新本地节点；采用未保存快照，不改源文件或调用远程写入",
  );
  await page.getByLabel("平台项目", { exact: true }).selectOption("102");
  await page.getByLabel("新工作流名称", { exact: true }).fill("隔离项目 B");
  await page.getByRole("button", { name: "创建本地草稿", exact: true }).click();
  await page
    .locator(".workflow-tabs")
    .getByRole("button", { name: /隔离项目 B/ })
    .waitFor();
  await page
    .locator(".task-component")
    .filter({ hasText: "SQL" })
    .dragTo(page.locator(".dag-canvas"));
  await page
    .locator(".react-flow__node")
    .filter({ hasText: "SQL_1" })
    .waitFor();
  checks.push("从平台已适配组件拖入 SQL 新节点，B 标签保持独立项目上下文");
  await page
    .locator(".workflow-tabs")
    .getByRole("button", { name: /每日订单入仓/ })
    .click();
  await page.getByRole("button", { name: "预览保存平台", exact: true }).click();
  const dialog = page
    .locator(".review-dialog")
    .filter({ hasText: "审批具体冻结计划" });
  await dialog.waitFor();
  assert((await dialog.innerText()).includes("101"));
  assert(!(await dialog.innerText()).includes('"projectCode": "102"'));
  await dialog.getByRole("button", { name: "取消", exact: true }).click();
  checks.push("顶部改为项目 B 后，A 标签冻结计划仍固定平台项目 101");
  await frozen("预览保存平台");
  let plans = (await api("plans", { localProjectId: project.id })).plans;
  assert(
    plans.some(
      (p) =>
        p.action === "save" &&
        p.status === "success" &&
        p.payload.mode === "simulation",
    ),
  );
  await frozen("发布");
  await frozen("手动运行");
  plans = (await api("plans", { localProjectId: project.id })).plans;
  assert(plans.some((p) => p.action === "publish" && p.status === "success"));
  assert(plans.some((p) => p.action === "run" && p.status === "accepted"));
  checks.push(
    "模拟保存、发布和运行受理分别审批、分别记录；读回核对与业务验证不混淆",
  );
  await page.screenshot({ path: join(resultDir, "workflow-canvas.png") });
  await app.evaluate(({ BrowserWindow }) =>
    BrowserWindow.getAllWindows()[0].close(),
  );
  await app.close().catch(() => {});
  await launch();
  await page.locator(".rail-button").filter({ hasText: "工作空间" }).click();
  await page.getByRole("button", { name: "工作流画布", exact: true }).click();
  const restored = await api("workflowDrafts", { localProjectId: project.id });
  assert.equal(restored.length, 2);
  assert(
    restored.some(
      (d) =>
        d.context.projectCode === "102" &&
        d.document.taskDefinitionList.length === 1,
    ),
  );
  checks.push("重启恢复多个工作流及未完成本地节点，不重复写远程");
  assert.equal(errors.length, 0, errors.join("\n"));
  await writeFile(
    join(resultDir, "report.json"),
    JSON.stringify(
      {
        at: new Date().toISOString(),
        packaged: !!packaged,
        checks,
        errors,
        realIntegration: false,
        data,
      },
      null,
      2,
    ),
  );
  console.log(
    "PASS " + checks.length + " workflow desktop checks\n" + checks.join("\n"),
  );
} catch (error) {
  console.error(error);
  await page
    ?.screenshot({ path: join(resultDir, "failure.png") })
    .catch(() => {});
  await writeFile(
    join(resultDir, "failure.json"),
    JSON.stringify({ checks, errors, error: String(error) }, null, 2),
  );
  process.exitCode = 1;
} finally {
  await app?.close().catch(() => {});
}
