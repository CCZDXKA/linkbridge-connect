import assert from "node:assert/strict";
import { test } from "node:test";
import { action, find, gatewayUI, nodes, text } from "./gateway-ui.test-helper.ts";
import { linkBridgeUrls } from "./linkbridge.ts";

const tick = () => new Promise<void>(resolve => setImmediate(resolve));
const initial = { available: true, webEnabled: false, active: false, canUndo: false };

function home(invoke: (name: string, args?: any) => Promise<unknown>) {
  let mounted = false;
  const ui = gatewayUI(invoke, {
    useEffect(effect) {
      if (mounted) return;
      mounted = true;
      effect();
    }
  });
  const opened: string[] = [];
  const launch = { running: false, busy: false, unavailableReason: null };
  const render = ui.mount(ui.LinkBridgeHome, {
    codexLaunch: launch, onOpenUrl: (url: string) => opened.push(url), onOpenExtensions: () => opened.push("extensions")
  });
  return { render, opened, launch };
}

test("一键导入仅发送固定动作，等待本机确认并刷新状态，保留启动、拓展和引导入口", async () => {
  const calls: any[] = [];
  let status = { ...initial };
  let finish!: () => void;
  const dialog = new Promise<void>(resolve => { finish = resolve; });
  const { render, opened, launch } = home(async (name, args) => {
    calls.push([name, args]);
    if (name === "linkbridge_status") return status;
    if (args.action === "key") await dialog;
    if (args.action === "web" || args.action === "disable") status = { ...status, webEnabled: args.action === "web" };
    if (args.action === "key" || args.action === "restore") status = { ...status, active: args.action === "key", canUndo: args.action === "key" };
  });
  assert.equal(action(render(), "启用并打开工作台").disabled, true);
  await tick();
  assert.deepEqual(calls, [["linkbridge_status", undefined]]);
  assert.equal(action(render(), "恢复 Codex 配置").disabled, true);
  assert.equal(action(render(), "恢复 Claude 配置").disabled, true);
  assert.equal(find(render(), p => p.state === launch).props.state, launch);
  for (const label of ["获取密钥", "下载 Codex", "下载 Claude", "使用教程", "管理拓展"]) action(render(), label).onClick();
  assert.deepEqual(opened, [linkBridgeUrls.keys, linkBridgeUrls.codex, linkBridgeUrls.claude, linkBridgeUrls.guide, "extensions"]);
  const step = () => text(find(render(), p => p["aria-current"] === "step"));
  assert.match(step(), /登录工作台/);
  action(render(), "启用并打开工作台").onClick();
  await tick();
  assert.match(step(), /选密钥和模型/);
  assert.equal(action(render(), "打开工作台").disabled, false);
  const buttons = nodes(render()).filter(n => n.type === "button" && n.props.className !== "lb-link");
  const key = buttons.find(n => text(n).startsWith("粘贴 API 密钥"))!;
  const file = buttons.find(n => text(n).startsWith("导入加密文件"))!;
  key.props.onClick();
  key.props.onClick();
  await tick();
  assert.equal(action(render(), "打开工作台").disabled, true);
  assert.equal(calls.at(-1)?.[0], "linkbridge_open");
  assert.match(text(render()), /请在本机窗口继续/);
  finish();
  await tick();
  assert.match(step(), /确认后重启/);
  assert.match(text(render()), /已应用 LinkBridge Cloud 配置/);
  assert.equal(action(render(), "恢复 Codex 配置").disabled, false);
  action(render(), "恢复 Codex 配置").onClick();
  await tick();
  assert.equal(action(render(), "恢复 Codex 配置").disabled, true);
  file.props.onClick();
  await tick();
  action(render(), "管理 Codex 连接").onClick();
  await tick();
  action(render(), "关闭网页导入").onClick();
  await tick();
  assert.equal(action(render(), "启用并打开工作台").disabled, false);
  assert.deepEqual(calls, [["linkbridge_status", undefined], ...["web", "key", "restore", "file", "profiles", "disable"]
    .flatMap(action => [["linkbridge_open", { action }], ["linkbridge_status", undefined]])]);
});

test("Claude Desktop 与 Codex 分别显示配置及恢复状态", async () => {
  const operations: string[] = [];
  let status = { ...initial, claudeActive: true, canUndoClaude: true };
  const { render } = home(async (name, args) => {
    if (name === "linkbridge_status") return status;
    operations.push(args.action);
    status = { ...status, active: true, canUndoClaude: false };
  });
  render();
  await tick();
  assert.match(text(render()), /已配置 Claude Desktop/);
  assert.doesNotMatch(text(render()), /已准备好使用 Codex/);
  assert.equal(action(render(), "恢复 Codex 配置").disabled, true);
  assert.equal(action(render(), "恢复 Claude 配置").disabled, false);
  action(render(), "恢复 Claude 配置").onClick();
  await tick();
  assert.deepEqual(operations, ["restore-claude"]);
  assert.match(text(render()), /已配置 Codex 和 Claude Desktop/);
  assert.equal(action(render(), "恢复 Claude 配置").disabled, true);
});

test("导入状态不可用时阻止写入，允许重试，不在页面显示内部异常", async () => {
  let status: typeof initial | null = null;
  const { render } = home(async name => {
    if (name === "linkbridge_status" && status) return status;
    throw new Error("private-diagnostic");
  });
  render();
  await tick();
  assert.match(text(render()), /读取导入状态失败/);
  assert.doesNotMatch(text(render()), /private-diagnostic/);
  assert.equal(action(render(), "管理 Codex 连接").disabled, true);
  status = { ...initial, available: false };
  action(render(), "刷新状态").onClick();
  await tick();
  assert.match(text(render()), /适用于当前系统的完整安装包/);
  assert.equal(action(render(), "启用并打开工作台").disabled, true);
  status = initial;
  action(render(), "刷新状态").onClick();
  await tick();
  action(render(), "启用并打开工作台").onClick();
  await tick();
  assert.match(text(render()), /网页导入未完成，请改用「粘贴 API 密钥」/);
  assert.doesNotMatch(text(render()), /private-diagnostic/);
  assert.equal(action(render(), "启用并打开工作台").disabled, false);
});
