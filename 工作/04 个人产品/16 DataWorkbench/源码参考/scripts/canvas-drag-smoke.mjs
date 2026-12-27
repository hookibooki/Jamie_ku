import { _electron as electron } from "@playwright/test";
import { mkdir, writeFile } from "node:fs/promises";
import { resolve, join } from "node:path";
import assert from "node:assert/strict";

const dir = resolve("test-results/canvas-drag");
await mkdir(dir, { recursive: true });
const data = resolve(`.local-data/workflow-desktop-${Date.now()}`);
const packaged = process.env.DWB_PACKAGED_EXE;
const env = { ...process.env, DWB_DATA_DIR: data };
delete env.ELECTRON_RUN_AS_NODE;
const launchOptions = {
  ...(packaged ? { executablePath: resolve(packaged) } : {}),
  args: packaged ? [`--user-data-dir=${data}`] : ["."],
  env,
};
let app = await electron.launch(launchOptions);
const checks = [],
  errors = [],
  warnings = [];
let metrics;
let page;
async function api(method, input) {
  const r = await page.evaluate(
    async ({ method, input }) => window.workbench[method](input),
    { method, input },
  );
  assert(r.ok, JSON.stringify(r));
  return r.value;
}
async function observeStart() {
  await page.evaluate(() => {
    window.dragTrace = [];
    window.dragTraceRunning = true;
    const sample = () => {
      const pane = document
        .querySelector(".dag-canvas")
        .getBoundingClientRect();
      const nodes = [...document.querySelectorAll(".react-flow__node")].map(
        (el) => {
          const r = el.getBoundingClientRect(),
            style = getComputedStyle(el);
          return {
            id: el.dataset.id,
            visibility: style.visibility,
            transform: style.transform,
            x: r.x,
            y: r.y,
            visible:
              r.right > pane.left &&
              r.left < pane.right &&
              r.bottom > pane.top &&
              r.top < pane.bottom,
          };
        },
      );
      window.dragTrace.push({
        nodes,
        viewport: document.querySelector(".react-flow__viewport").style
          .transform,
      });
      if (window.dragTraceRunning) requestAnimationFrame(sample);
    };
    sample();
  });
}
async function dragNode(id, deltaX, deltaY, slow = false) {
  const node = page.locator(`.react-flow__node[data-id="${id}"]`);
  const r = await node.boundingBox();
  await page.mouse.move(r.x + r.width / 2, r.y + r.height / 2);
  await page.mouse.down();
  for (let s = 1; s <= 24; s++) {
    await page.mouse.move(
      r.x + r.width / 2 + (deltaX * s) / 24,
      r.y + r.height / 2 + (deltaY * s) / 24,
    );
    if (slow) await page.waitForTimeout(25);
  }
  await page.mouse.up();
}
try {
  page = await app.firstWindow();
  page.setDefaultTimeout(20000);
  page.on("pageerror", (e) => errors.push(e.message));
  page.on("console", (m) => {
    if (/React Flow|NaN|Infinity|ResizeObserver/i.test(m.text()))
      warnings.push(m.text());
  });
  await page.getByRole("button", { name: "进入演示工作空间" }).click();
  await page.locator(".file-tab").filter({ hasText: "每日订单.sql" }).waitFor();
  const boot = await api("bootstrap", {}),
    project = boot.projects.find((p) => p.demo);
  await page.getByRole("button", { name: "工作流画布", exact: true }).click();
  await page.getByLabel("平台项目", { exact: true }).selectOption("101");
  await page.getByLabel("新工作流名称", { exact: true }).fill("连续拖动回归");
  await page.getByRole("button", { name: "创建本地草稿", exact: true }).click();
  await page
    .locator(".workflow-tabs")
    .getByRole("button", { name: /连续拖动回归/ })
    .waitFor();
  const palette = page.locator(".task-component").filter({ hasText: "SQL" });
  await page.waitForFunction(() =>
    [...document.querySelectorAll(".task-component")].some(
      (el) => el.draggable && !el.disabled && el.textContent.includes("SQL"),
    ),
  );
  await palette.dragTo(page.locator(".dag-canvas"), {
    targetPosition: { x: 150, y: 150 },
  });
  await page.locator(".react-flow__node").waitFor();
  await palette.dragTo(page.locator(".dag-canvas"), {
    targetPosition: { x: 350, y: 270 },
  });
  assert.equal(await page.locator(".react-flow__node").count(), 2);
  await page.getByTitle("fit view", { exact: false }).click();
  await page.waitForTimeout(500);
  const ids = await page
    .locator(".react-flow__node")
    .evaluateAll((els) => els.map((el) => el.dataset.id));
  await observeStart();
  for (let round = 0; round < 6; round++) {
    await dragNode(
      ids[round % 2],
      round % 2 ? -35 : 35,
      round % 2 ? -15 : 15,
      true,
    );
  }
  await page.evaluate(() => {
    window.dragTraceRunning = false;
  });
  const trace = await page.evaluate(() => window.dragTrace);
  await writeFile(join(dir, "trace.json"), JSON.stringify(trace, null, 2));
  const hiddenFrames = trace.filter((frame) =>
    frame.nodes.some((n) => n.visibility === "hidden"),
  );
  const allGoneFrames = trace.filter(
    (frame) => frame.nodes.length !== 2 || frame.nodes.every((n) => !n.visible),
  );
  const viewports = new Set(trace.map((f) => f.viewport));
  metrics = {
    frames: trace.length,
    hiddenFrames: hiddenFrames.length,
    allGoneFrames: allGoneFrames.length,
    viewportTransforms: viewports.size,
  };
  assert.equal(
    hiddenFrames.length,
    0,
    `${hiddenFrames.length}/${trace.length} frames contain hidden nodes`,
  );
  assert.equal(allGoneFrames.length, 0, "Nodes disappeared from the viewport");
  assert.equal(
    viewports.size,
    1,
    `Viewport moved ${viewports.size} times during interior node drag`,
  );
  assert.equal(warnings.length, 0, warnings.slice(0, 5).join("\n"));
  checks.push(
    "从组件拖入两个 SQL 后连续慢拖 6 次：逐帧无隐藏、无消失、视角不跳动、无画布警告",
  );
  await observeStart();
  const edgeCanvas = await page.locator(".dag-canvas").boundingBox();
  const edgeNode = await page
    .locator(`.react-flow__node[data-id="${ids[0]}"]`)
    .boundingBox();
  const edgeDelta =
    edgeCanvas.x + edgeCanvas.width - 15 - (edgeNode.x + edgeNode.width / 2);
  await dragNode(ids[0], edgeDelta, 0, true);
  await page.waitForTimeout(500);
  await dragNode(ids[0], -edgeDelta, 0, true);
  await page.evaluate(() => {
    window.dragTraceRunning = false;
  });
  const edgeTrace = await page.evaluate(() => window.dragTrace);
  assert.equal(
    new Set(edgeTrace.map((f) => f.viewport)).size,
    1,
    "Dragging near the boundary must not pan the whole diagram",
  );
  assert(
    edgeTrace.every(
      (f) =>
        f.nodes.length === 2 &&
        f.nodes.some((n) => n.visible) &&
        f.nodes.every((n) => n.visibility !== "hidden"),
    ),
  );
  checks.push("节点拖到画布边缘再拖回：视角固定，其他节点不被带出视野");
  await page.waitForTimeout(650);
  const drafts = await api("workflowDrafts", { localProjectId: project.id });
  const draft = drafts.find(
    (d) => d.document.workflowDefinition.name === "连续拖动回归",
  );
  assert(draft);
  assert.equal(draft.document.taskDefinitionList.length, 2);
  const locations = JSON.parse(draft.document.workflowDefinition.locations);
  assert.equal(locations.length, 2);
  assert(locations.every((l) => Number.isFinite(l.x) && Number.isFinite(l.y)));
  checks.push("连续拖动后两个节点及有限坐标均持久化，未丢节点");
  const first = page.locator(`.react-flow__node[data-id="${ids[0]}"]`);
  await first.click();
  await first.focus();
  await page.keyboard.press("ArrowRight");
  await page.waitForTimeout(650);
  const keyboardDraft = (
    await api("workflowDrafts", { localProjectId: project.id })
  ).find((d) => d.context.draftId === draft.context.draftId);
  const keyboardLocations = JSON.parse(
    keyboardDraft.document.workflowDefinition.locations,
  );
  assert(
    keyboardLocations.find((l) => String(l.taskCode) === ids[0]).x >
      locations.find((l) => String(l.taskCode) === ids[0]).x,
  );
  checks.push("键盘微调位置仍可保存");
  await app.close();
  app = await electron.launch(launchOptions);
  page = await app.firstWindow();
  await page
    .getByRole("heading", { name: "让每一次修改，都有迹可循。" })
    .waitFor();
  await page.locator(".rail-button").filter({ hasText: "工作空间" }).click();
  await page.getByRole("button", { name: "工作流画布", exact: true }).click();
  await page.locator(".react-flow__node").first().waitFor();
  const restored = (
    await api("workflowDrafts", { localProjectId: project.id })
  ).find((d) => d.context.draftId === draft.context.draftId);
  assert.deepEqual(
    JSON.parse(restored.document.workflowDefinition.locations),
    keyboardLocations,
  );
  assert.equal(await page.locator(".react-flow__node").count(), 2);
  const hidden = await page
    .locator(".react-flow__node")
    .evaluateAll(
      (els) =>
        els.filter((el) => getComputedStyle(el).visibility === "hidden").length,
    );
  assert.equal(hidden, 0);
  checks.push("重启后两个节点及最终位置恢复，均可见");
  await page.screenshot({ path: join(dir, "canvas.png") });
} catch (e) {
  errors.push(String(e));
  await page?.screenshot({ path: join(dir, "failure.png") }).catch(() => {});
} finally {
  await writeFile(
    join(dir, "report.json"),
    JSON.stringify(
      {
        at: new Date().toISOString(),
        packaged: !!packaged,
        data,
        metrics,
        checks,
        errors,
        warnings,
      },
      null,
      2,
    ),
  );
  await app.close();
}
console.log(
  JSON.stringify({ checks, errors, warningCount: warnings.length }, null, 2),
);
if (errors.length) process.exitCode = 1;
