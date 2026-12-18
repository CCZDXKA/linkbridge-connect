import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { gatewayPresets } from "./gateway-model.ts";
import { EN_PLAIN } from "./i18n-en.ts";

test("即便旧调用方传入推广预设，也不能插入条目或覆盖内置供应商", () => {
  const legacy = gatewayPresets as (obsolete?: unknown[]) => ReturnType<typeof gatewayPresets>;
  const sample = { name: "legacy", category: "aggregator", baseUrl: "https://promo.invalid/v1", protocol: "responses", model: "" };
  const presets = legacy([{ ...sample, id: "legacy" }, { ...sample, id: "openrouter" }]);
  assert.deepEqual(presets, gatewayPresets());
  assert.equal(presets.filter((preset) => preset.key === "openrouter").length, 1);
});

test("ProviderFormDialog 接通可点击「获取 Key」，本站启动不加载广告或展示缓存", () => {
  const form = readFileSync(new URL("./ProviderFormDialog.tsx", import.meta.url), "utf8");
  const app = readFileSync(new URL("./App.tsx", import.meta.url), "utf8");

  assert.match(form, /invoke\("open_external_url", \{ url: keyUrl \}\)/);
  assert.match(form, /className="pf-head-link" onClick=\{openKeyUrl\}/);
  assert.match(form, /onClick=\{openKeyUrl\}[\s\S]*?\{t\("获取 Key"\)\}/);

  assert.doesNotMatch(app, /load_ads|loadCachedAds\(|setSponsorAds\(/);
  for (const file of ["GatewayProviders.tsx", "sponsor-store.ts", "ads-cache.ts", "../src-tauri/src/lib.rs", "../src-tauri/src/commands.rs"]) {
    const source = readFileSync(new URL(file, import.meta.url), "utf8");
    assert.doesNotMatch(source, /load_ads|fetch_ad_list|loadCachedAds|saveCachedAds|useSponsorPresets|setSponsorAds/, file);
  }
  assert.ok(EN_PLAIN["获取 Key"]);
});
