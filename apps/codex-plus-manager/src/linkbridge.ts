import type { Language } from "./i18n";

export const CONNECT_VERSION = "2.1.5";

export const linkBridgeUrls = {
  guide: "https://linkbridgecloud.com/docs/zh-cn/clients/codex/#connect",
  keys: "https://linkbridgecloud.com/keys",
  codex: "https://openai.com/codex/",
  claude: "https://claude.com/download",
  source: "https://linkbridgecloud.com/download/connect/LinkBridge-Connect-2.1.5-source.zip",
  upstream: "https://github.com/BigPizzaV3/CodexPlusPlus"
} as const;

export function linkBridgeGuideUrl(language: Language) {
  return language === "en" ? "https://linkbridgecloud.com/docs/en/clients/codex/#connect" : linkBridgeUrls.guide;
}

// The webview never receives a key, file path, or import payload.
export type LinkBridgeStatus = {
  available: boolean;
  active: boolean;
  webEnabled: boolean;
  canUndo: boolean;
  claudeActive: boolean;
  canUndoClaude: boolean;
};
export type LinkBridgeAction = "web" | "disable" | "key" | "file" | "profiles" | "restore" | "restore-claude";
