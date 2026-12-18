export const linkBridgeUrls = {
  guide: "https://linkbridgecloud.com/docs/zh-cn/clients/codex/#connect",
  keys: "https://linkbridgecloud.com/keys",
  codex: "https://openai.com/codex/",
  source: "https://linkbridgecloud.com/download/connect/LinkBridge-Connect-2.1.1-source.zip",
  upstream: "https://github.com/BigPizzaV3/CodexPlusPlus"
} as const;

// The webview never receives a key, file path, or import payload.
export type LinkBridgeStatus = {
  available: boolean;
  active: boolean;
  webEnabled: boolean;
  canUndo: boolean;
};
export type LinkBridgeAction = "web" | "disable" | "key" | "file" | "profiles" | "restore";
