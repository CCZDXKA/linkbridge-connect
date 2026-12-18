import { invoke } from "@tauri-apps/api/core";
import { useCallback, useEffect, useRef, useState } from "react";
import {
  ArrowRight, BookOpen, Check, ChevronRight, Download, FileLock2, KeyRound, LoaderCircle,
  Puzzle, RefreshCw, RotateCcw, Settings2, TriangleAlert
} from "lucide-react";
import { CodexLaunchButton, type CodexLaunchState } from "./CodexLaunchButton";
import { AgentGlyph } from "./hub-shared";
import { getLanguage, t } from "./i18n";
import { linkBridgeGuideUrl, linkBridgeUrls, type LinkBridgeAction, type LinkBridgeStatus } from "./linkbridge";
import { TopbarActions } from "./TopbarActions";

type Props = {
  codexLaunch: CodexLaunchState;
  onOpenUrl: (url: string) => Promise<void>;
  onOpenExtensions: () => void;
};

function ImportIllustration({ claude }: { claude: boolean }) {
  return (
    <div className="lb-diagram" aria-hidden="true">
      <span><img alt="" src="/linkbridge-mark.png" /></span>
      <svg viewBox="0 0 160 106" preserveAspectRatio="none" fill="none" stroke="currentColor" strokeWidth="1.6">
        <path d="M0 53C44 53 38 11 80 11S116 53 160 53 M0 53H160 M0 53C44 53 38 95 80 95S116 53 160 53" />
        {[11, 53, 95].map(y => <circle key={y} cx="80" cy={y} r="5.5" />)}
      </svg>
      <span><AgentGlyph agent={claude ? "claude-desktop" : "codex"} /></span>
    </div>
  );
}

export function LinkBridgeHome({ codexLaunch, onOpenUrl, onOpenExtensions }: Props) {
  const [status, setStatus] = useState<LinkBridgeStatus | null>(null);
  const [statusError, setStatusError] = useState(false);
  const [actionError, setActionError] = useState<LinkBridgeAction | null>(null);
  const [pending, setPending] = useState<LinkBridgeAction | null>(null);
  const sequence = useRef(0);
  const busy = useRef(false);

  const refresh = useCallback(async () => {
    const request = ++sequence.current;
    try {
      const next = await invoke<LinkBridgeStatus>("linkbridge_status");
      if (request === sequence.current) {
        setStatus(next);
        setStatusError(false);
      }
    } catch {
      if (request === sequence.current) {
        setStatus(null);
        setStatusError(true);
      }
    }
  }, []);

  useEffect(() => {
    const onFocus = () => { if (!busy.current) void refresh(); };
    onFocus();
    if (typeof window === "undefined") return;
    window.addEventListener("focus", onFocus);
    return () => {
      sequence.current++;
      window.removeEventListener("focus", onFocus);
    };
  }, [refresh]);

  async function run(action: LinkBridgeAction) {
    if (busy.current || !status?.available || (action === "restore" && !status.canUndo)
      || (action === "restore-claude" && !status.canUndoClaude)) return;
    busy.current = true;
    setPending(action);
    setActionError(null);
    try {
      await invoke("linkbridge_open", { action });
    } catch {
      setActionError(action);
    } finally {
      await refresh();
      busy.current = false;
      setPending(null);
    }
  }

  const disabled = pending !== null || !status?.available;
  const enabled = status?.webEnabled;
  const codex = !!status?.active;
  const claude = !!status?.claudeActive;
  const active = codex || claude;
  const current = active ? 2 : enabled ? 1 : 0;
  const steps = [t("登录工作台"), t("选密钥和模型，点「一键导入」"), t("确认后重启所选应用")];
  const problem = statusError ? t("读取导入状态失败，请重新检查。")
    : status && !status.available ? t("未找到导入组件，请从使用教程下载适用于当前系统的完整安装包。")
    : actionError === "web" ? t("网页导入未完成，请改用「粘贴 API 密钥」或查看使用教程。")
    : actionError ? t("操作未完成，请检查本机提示后重试，或查看使用教程。") : null;

  return (
    <div className="lb-home">
      <TopbarActions>
        <button className="lb-link" type="button" onClick={() => void onOpenUrl(linkBridgeUrls.codex)}><Download />{t("下载 Codex")}</button>
        <button className="lb-link" type="button" onClick={() => void onOpenUrl(linkBridgeUrls.claude)}><Download />{t("下载 Claude")}</button>
        <button className="lb-link" type="button" onClick={() => void onOpenUrl(linkBridgeGuideUrl(getLanguage()))}><BookOpen />{t("使用教程")}</button>
      </TopbarActions>
      {problem ? (
        <div role="alert" className="lb-alert">
          <TriangleAlert /><span>{problem}</span>
          <button type="button" className="lb-link" disabled={!!pending} onClick={() => { setActionError(null); void refresh(); }}>
            <RefreshCw />{t("刷新状态")}
          </button>
        </div>
      ) : null}
      <section className="lb-hero">
        <div className="lb-intro">
          <div>
            <div className="lb-status" role="status" data-active={!!active}>
              {active ? <Check /> : <i />}
              {active ? t("已应用 LinkBridge Cloud 配置") : !status ? (statusError ? t("状态未知") : t("正在检查配置…"))
                : !status.available ? t("导入不可用") : enabled ? t("网页导入已启用") : t("网页导入未启用")}
            </div>
            <h2>{claude ? (codex ? t("已配置 Codex 和 Claude Desktop") : t("已配置 Claude Desktop"))
              : codex ? t("已准备好使用 Codex") : t("导入 Codex 或 Claude Desktop")}</h2>
            <p>{claude ? t("重启 Claude Desktop，在 Code 或 Cowork 中选择模型。")
              : codex ? t("重启 Codex 后，新建对话即可切换模型和推理强度。")
              : enabled ? t("在工作台的「接入客户端」选密钥，导入前先保存剪贴板内容。")
              : t("在工作台选择应用、密钥和模型，在本机核对后应用。")}</p>
            <div className="lb-actions">
              <button type="button" className="lb-primary" disabled={disabled} onClick={() => void run("web")}>
                {enabled ? t("打开工作台") : t("启用并打开工作台")}
                {pending === "web" ? <LoaderCircle className="animate-spin" /> : <ArrowRight />}
              </button>
              {enabled ? (
                <button type="button" className="lb-link" disabled={disabled} onClick={() => void run("disable")}>{t("关闭网页导入")}</button>
              ) : null}
            </div>
          </div>
          <ImportIllustration claude={claude && !codex} />
        </div>
        <ol className="lb-steps">
          {steps.map((step, index) => (
            <li key={index} aria-current={index === current ? "step" : undefined} data-done={index < current}>
              <span>{index < current ? <Check /> : index + 1}</span>{step}
            </li>
          ))}
        </ol>
      </section>
      <section className="lb-local">
        <div className="lb-local-title">
          <h3>{t("其他导入方式")}</h3>
          <button type="button" className="lb-link" onClick={() => void onOpenUrl(linkBridgeUrls.keys)}>{t("获取密钥")}<ChevronRight /></button>
        </div>
        <div className="lb-options">
          <button type="button" disabled={disabled} onClick={() => void run("key")}>
            <KeyRound /><span><strong>{t("粘贴 API 密钥")}</strong>{t("在本机窗口输入密钥并预览")}</span><ChevronRight />
          </button>
          <button type="button" disabled={disabled} onClick={() => void run("file")}>
            <FileLock2 /><span><strong>{t("导入加密文件")}</strong>{t("选择从工作台下载的配置文件")}</span><ChevronRight />
          </button>
        </div>
        <div className="lb-manage">
          <button type="button" className="lb-link" disabled={disabled} onClick={() => void run("profiles")}><Settings2 />{t("管理 Codex 连接")}</button>
          <button type="button" className="lb-link" disabled={disabled || !status?.canUndo} onClick={() => void run("restore")}><RotateCcw />{t("恢复 Codex 配置")}</button>
          <button type="button" className="lb-link" disabled={disabled || !status?.canUndoClaude} onClick={() => void run("restore-claude")}><RotateCcw />{t("恢复 Claude 配置")}</button>
          {pending && pending !== "web" && pending !== "disable" ? <span role="status"><LoaderCircle className="animate-spin" />{t("请在本机窗口继续")}</span> : null}
        </div>
      </section>
      <section className="lb-start">
        <div>
          <h3>{t("使用 Codex 增强功能")}</h3>
          <p>{t("从这里启动 Codex，点击左侧的 LinkBridge Connect，即可在目录中切换供应商、模型与插件、外观与阅读等页面。")}</p>
        </div>
        <button className="lb-link" type="button" disabled={!!pending} onClick={onOpenExtensions}><Puzzle />{t("管理拓展")}</button>
        <CodexLaunchButton state={codexLaunch} />
      </section>
    </div>
  );
}
