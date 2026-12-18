import assert from "node:assert/strict";
import { it } from "node:test";
import { readAppSource } from "./app-source.test-helper.ts";

it("启动不检查上游更新、不加载广告，侧栏工具列表、设置等本地加载照常完成并释放隐藏窗口", async () => {
  const source = readAppSource();
  const effect = source.slice(source.indexOf("    void refreshTools(true);"));
  const startup = effect.slice(0, effect.indexOf("  }, []);"));
  const events: string[] = [];
  const noOp = async () => {};
  const dependencies = {
    refreshTools: async () => { events.push("tools"); },
    run: async (task: () => Promise<unknown>) => await task(),
    call: async () => ({ showUpdate: false }),
    consumePendingManagerNavigation: async () => false,
    setRoute: noOp,
    checkUpdate: async () => { events.push("update"); },
    refreshOverview: noOp,
    refreshAds: async () => { events.push("ads"); },
    refreshSettings: async () => { events.push("settings"); return null; },
    setSettingsFocus: noOp,
    refreshEnvConflicts: noOp,
    refreshProviderSyncTargets: noOp,
    refreshPendingProviderImport: noOp,
    refreshPendingDreamSkinCommunity: noOp,
    refreshPendingExtensionInstall: noOp,
    refreshPendingResourceImport: noOp,
    releaseMainWindowWhenHidden: () => { events.push("release"); },
  };
  // 仅去掉 TS 泛型，让实际启动 effect 在受控异步依赖中运行。
  new Function(...Object.keys(dependencies), startup.replace(/call<StartupResult>/g, "call"))(
    ...Object.values(dependencies),
  );
  await new Promise((resolve) => setImmediate(resolve));
  assert.ok(!events.includes("ads"));
  assert.ok(!events.includes("update"));
  assert.ok(events.includes("tools"));
  assert.ok(events.includes("settings"));
  assert.ok(events.includes("release"));
});
