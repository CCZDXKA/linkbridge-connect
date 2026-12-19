import assert from "node:assert/strict";
import test from "node:test";
import ts from "typescript";
import { UpdateNotifications, scheduleUpdateChecks, UPDATE_CHECK_INTERVAL_MS } from "./update-notification.ts";
import { readAppSource } from "./app-source.test-helper.ts";

const source = readAppSource();
const file = ts.createSourceFile("App.tsx", source, ts.ScriptTarget.Latest, true, ts.ScriptKind.TSX);

function handler(name: string, dependencies: Record<string, unknown>): (...args: any[]) => Promise<void> {
  let expression = "";
  const visit = (node: ts.Node) => {
    if (ts.isVariableDeclaration(node) && node.name.getText(file) === name && node.initializer) expression = node.initializer.getText(file);
    ts.forEachChild(node, visit);
  };
  visit(file);
  assert.ok(expression, `missing ${name}`);
  const javascript = ts.transpileModule(`const handler = ${expression};`, { compilerOptions: { target: ts.ScriptTarget.ES2022 } }).outputText;
  return new Function(...Object.keys(dependencies), `${javascript}; return handler;`)(...Object.values(dependencies));
}

const release = {
  status: "ok", message: "发现可用更新。", currentVersion: "1.10.0", latestVersion: "1.11.0",
  releaseSummary: "### 新增\n- **更新弹窗**", updateAvailable: true, assetName: "LinkBridge-Connect-1.11.0-mac-universal.dmg", assetSize: 10485760,
};

test("actual update check keeps About data, never prompts in the background, and allows manual prompts", async () => {
  const notices: unknown[] = [];
  const updates: unknown[] = [];
  const prompts: unknown[] = [];
  const notifications = new UpdateNotifications(() => ({ getItem: () => null, setItem: () => {} }));
  notifications.setPreferences({ autoCheck: true, skippedVersion: "", autoDownload: true });
  const pending = { current: null };
  let response: any = release;
  const check = handler("checkUpdate", {
    setUpdateChecking: () => {}, setUpdateInstallProgress: () => {},
    updateCheckPending: pending, updateInstallPending: { current: false },
    call: async () => { if (response instanceof Error) throw response; return response; },
    setUpdate: (value: unknown) => updates.push(value), setUpdatePrompt: (value: unknown) => prompts.push(value),
    updateNotifications: { current: notifications }, showNotice: (...args: unknown[]) => notices.push(args),
    t: (value: string) => value, stringifyError: String, ensureUpdatePreferences: async () => {},
  });
  // 后台检查到新版本不弹窗：只记下结果（侧栏卡片和「版本与更新」据此提示）。
  await check(true);
  assert.deepEqual(prompts, []);
  assert.equal(updates.length, 1);
  notifications.muteToday();
  await check(true);
  assert.equal(prompts.length, 0);
  assert.equal(updates.length, 2, "About remains usable while automatic reminders are muted");
  await check(false);
  assert.equal(prompts.length, 1, "manual checks open the dialog even when muted");
  response = { ...release, status: "failed" };
  await check(true);
  assert.equal(updates.length, 3, "background failures preserve the previous usable release");
  assert.equal(notices.length, 0);
  response = new Error("offline");
  await check(true);
  assert.equal(notices.length, 0);
  await check(false);
  assert.equal(notices.length, 1);
  assert.equal(pending.current, null);
});

test("a manual check reuses an in-flight background request and overrides today's mute", async () => {
  const notifications = new UpdateNotifications(() => ({ getItem: () => null, setItem: () => {} }));
  notifications.setPreferences({ autoCheck: true, skippedVersion: "", autoDownload: true });
  notifications.muteToday();
  const prompts: unknown[] = [];
  let requests = 0;
  let finish!: (value: unknown) => void;
  const response = new Promise((resolve) => { finish = resolve; });
  const check = handler("checkUpdate", {
    setUpdateChecking: () => {}, setUpdateInstallProgress: () => {},
    updateCheckPending: { current: null }, updateInstallPending: { current: false },
    call: async () => { requests++; return response; }, setUpdate: () => {},
    setUpdatePrompt: (value: unknown) => prompts.push(value), updateNotifications: { current: notifications },
    showNotice: () => {}, t: (value: string) => value, stringifyError: String, ensureUpdatePreferences: async () => {},
  });
  const background = check(true);
  await check(false);
  finish(release);
  await background;
  assert.equal(requests, 1);
  assert.deepEqual(prompts, [release]);
});

test("切换更新通道后，旧请求的迟到响应不会下载、弹窗或清掉新请求", async () => {
  const notifications = new UpdateNotifications(() => ({ getItem: () => null, setItem: () => {} }));
  const pending = { current: null };
  const finish: Array<(result: unknown) => void> = [];
  const events: unknown[] = [];
  const check = handler("checkUpdate", {
    updateCheckPending: pending, updateInstallPending: { current: false }, updateNotifications: { current: notifications },
    call: () => new Promise(resolve => finish.push(resolve)),
    setUpdate: (value: unknown) => events.push(value), setUpdatePrompt: () => events.push("prompt"),
    setUpdateChecking: () => {}, setUpdateInstallProgress: () => {}, showNotice: () => events.push("notice"),
    t: String, stringifyError: String,
  });
  const oldCheck = check();
  // 已保存的通道发生变化，取消对上个通道请求的复用。
  pending.current = null;
  const newCheck = check();
  finish[0]({ ...release, channel: "beta", prerelease: true });
  await oldCheck;
  assert.deepEqual(events, []);
  assert.ok(pending.current);
  finish[1](release);
  await newCheck;
  assert.deepEqual(events, [release, "prompt"]);
  assert.equal(pending.current, null);
});

test("background checks load saved preferences first, honor auto-check off and skipped versions, manual checks still prompt", async () => {
  const notifications = new UpdateNotifications(() => ({ getItem: () => null, setItem: () => {} }));
  const prompts: unknown[] = [];
  const notices: unknown[] = [];
  let requests = 0;
  let loads = 0;
  let saved = { autoCheck: false, skippedVersion: "", autoDownload: true };
  let response: any = release;
  const check = handler("checkUpdate", {
    setUpdateChecking: () => {}, setUpdateInstallProgress: () => {},
    updateCheckPending: { current: null }, updateInstallPending: { current: false },
    call: async () => { requests++; return response; }, setUpdate: () => {},
    setUpdatePrompt: (value: unknown) => prompts.push(value), updateNotifications: { current: notifications },
    showNotice: (...args: unknown[]) => notices.push(args), t: (value: string) => value, stringifyError: String,
    // 模拟启动时设置尚未加载：后台检查先读一次已保存的偏好。
    ensureUpdatePreferences: async () => { loads++; notifications.setPreferences(saved); },
  });
  await check(true);
  assert.equal(loads, 1);
  assert.equal(requests, 0, "auto-check off skips the network request entirely");
  await check(true);
  assert.equal(loads, 1, "preferences are read once and then kept in sync by settings updates");
  await check(false);
  assert.equal(requests, 1, "manual checks ignore the auto-check switch");
  assert.deepEqual(prompts, [release]);

  saved = { autoCheck: true, skippedVersion: "1.11.0", autoDownload: true };
  notifications.setPreferences(saved);
  await check(true);
  assert.equal(requests, 2);
  assert.equal(prompts.length, 1, "background checks never open the dialog");
  assert.equal(notifications.shouldRemind(release), false, "a skipped version hides the sidebar reminder");
  assert.equal(notices.length, 0);
  await check(false);
  assert.equal(prompts.length, 2, "manual checks still show the skipped version");
  response = { ...release, latestVersion: "v1.12.0" };
  await check(true);
  assert.equal(prompts.length, 2);
  assert.equal(notifications.shouldRemind(response), true, "a newer release than the skipped one is reminded again");
});

test("installing the prompted release prevents duplicate downloads and preserves retry data on failure", async () => {
  const states: any[] = [];
  const updates: any[] = [];
  const calls: any[] = [];
  const pending = { current: false };
  let callback: (event: any) => void = () => {};
  let finish!: (result: unknown) => void;
  const result = new Promise((resolve) => { finish = resolve; });
  let unlistened = 0;
  const install = handler("performUpdate", {
    updateBlocked: "",
    update: { ...release, latestVersion: "v1.12.0" }, updateInstallPending: pending,
    setUpdateInstallProgress: (state: unknown) => states.push(state), setUpdate: (state: unknown) => updates.push(state),
    t: (value: string) => value, stringifyError: String, showNotice: () => {},
    window: { setTimeout: () => 1, clearTimeout: () => {} },
    listen: async (_event: string, listener: typeof callback) => { callback = listener; return () => unlistened++; },
    call: async (command: string, args: unknown) => { calls.push({ command, args }); return result; },
    run: async (task: () => unknown) => task(),
  });
  const offered = { ...release, assetUrl: "https://example.invalid/forged.dmg", assetSha256: "a".repeat(64) };
  const task = install(offered);
  await Promise.resolve();
  await install(offered);
  assert.deepEqual(calls, [{ command: "perform_update", args: { version: offered.latestVersion } }]);
  callback({ payload: { stage: "downloading", percent: 68 } });
  assert.equal(states.at(-1).percent, 68);
  callback({ payload: { stage: "verifying" } });
  assert.equal(states.at(-1).indeterminate, true);
  assert.match(states.at(-1).message, /校验/);
  finish({ status: "failed", message: "network failure", progress: 0 });
  await task;
  assert.equal(pending.current, false);
  assert.equal(unlistened, 1);
  assert.equal(states.at(-1).failed, true);
  assert.equal(updates.length, 0, "failure must not overwrite the verified release used for retry");
  await install(release);
  assert.equal(calls.length, 2);
});

test("a progress listener failure clears the installation lock and shows the error", async () => {
  const pending = { current: false };
  const states: any[] = [];
  const install = handler("performUpdate", {
    updateBlocked: "",
    update: release, updateInstallPending: pending, t: (value: string) => value, stringifyError: String,
    setUpdateInstallProgress: (state: unknown) => states.push(state), showNotice: () => {},
    window: { setTimeout: () => 1, clearTimeout: () => {} },
    listen: async () => { throw new Error("listener unavailable"); },
  });
  await install();
  assert.equal(pending.current, false);
  assert.equal(states.at(-1).failed, true);
  assert.match(states.at(-1).message, /listener unavailable/);
});

test("只在用户确认后下载，自动、手动、旧设置启用自动下载都只检查版本", async () => {
  const notifications = new UpdateNotifications(() => ({ getItem: () => null, setItem: () => {} }));
  notifications.setPreferences({ autoCheck: true, skippedVersion: "", autoDownload: true });
  const calls: string[] = [];
  const check = handler("checkUpdate", {
    updateCheckPending: { current: null }, updateInstallPending: { current: false },
    updateNotifications: { current: notifications }, setUpdate: () => {}, setUpdatePrompt: () => {},
    setUpdateChecking: () => {}, setUpdateInstallProgress: () => {},
    call: async (command: string) => { calls.push(command); return release; },
    showNotice: () => {}, t: String, stringifyError: String,
  });
  await check(true);
  await check(false);
  assert.deepEqual(calls, ["check_update", "check_update"]);
  assert.doesNotMatch(source, /call<UpdateResult>\("download_update"/);
});

test("未读取到偏好时不联网，仍可手动检查", async () => {
  const notifications = new UpdateNotifications(() => ({ getItem: () => null, setItem: () => {} }));
  const calls: string[] = [];
  const check = handler("checkUpdate", {
    updateCheckPending: { current: null }, updateInstallPending: { current: false },
    updateNotifications: { current: notifications }, ensureUpdatePreferences: async () => {},
    setUpdate: () => {}, setUpdatePrompt: () => {}, setUpdateChecking: () => {}, setUpdateInstallProgress: () => {},
    call: async (command: string) => { calls.push(command); return release; },
    showNotice: () => {}, t: String, stringifyError: String,
  });
  await check(true);
  assert.equal(calls.length, 0);
  await check(false);
  assert.deepEqual(calls, ["check_update"]);
});

test("自动检查延后启动，每四小时复查，卸载或关闭开关会取消定时器", () => {
  let checks = 0;
  const timers = new Map<number, () => void>();
  const bind = (task: () => void, delay: number) => { timers.set(delay, task); return delay; };
  const stop = scheduleUpdateChecks(() => { checks++; }, {
    setTimeout: bind, setInterval: bind,
    clearInterval: (id: number) => { timers.delete(id); }, clearTimeout: (id: number) => { timers.delete(id); },
  });
  assert.equal(checks, 0);
  timers.get(8000)!();
  assert.equal(checks, 1);
  assert.equal(UPDATE_CHECK_INTERVAL_MS, 4 * 60 * 60 * 1000);
  timers.get(UPDATE_CHECK_INTERVAL_MS)!();
  assert.equal(checks, 2);
  stop();
  assert.equal(timers.size, 0);
});

test("未完成的操作阻止更新，成功交给系统后不重复调用安装命令", async () => {
  const calls: string[] = [];
  const states: any[] = [];
  const pending = { current: false };
  const make = (updateBlocked: string) => handler("performUpdate", {
    update: release, updateBlocked, updateInstallPending: pending, t: String, stringifyError: String,
    setUpdateInstallProgress: (state: unknown) => states.push(state), showNotice: () => {},
    window: { setTimeout: () => 1, clearTimeout: () => {} }, listen: async () => () => {},
    call: async (command: string) => { calls.push(command); return { status: "ok", message: "已提交" }; },
  });
  await make("正在保存")();
  assert.deepEqual(calls, []);
  await make("")();
  await make("")();
  assert.deepEqual(calls, ["perform_update"]);
  assert.equal(states.at(-1).active, true);
});
