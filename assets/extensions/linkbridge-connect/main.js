// LinkBridge Connect · built-in LinkBridge tools (extension API v1).
// Single user script. Only Codex++'s own containers and local services are used.
(() => {
  "use strict";
  const host = window.codexPlus;
  if (!host || (host.host && host.host !== "codex")) return;
  if (host.apiVersion !== 1 || typeof host.extension !== "function") {
    host.toast?.("LinkBridge Connect 需要支持拓展接口 v1 的 Codex++。", { type: "warn" });
    return;
  }

  host.extension(ctx => {
    const notify = (message, type = "info") => {
      if (!ctx.disposed) ctx.toast(message, { type });
    };
    const node = (tag, label, css) => {
      const el = document.createElement(tag);
      if (label) el.textContent = label;
      if (css) el.style.cssText = css;
      return el;
    };

    // Attach only while opted in. The host removes the decoration on reload.
    let removeReader = null;
    function readingLabel() {
      return removeReader ? "关闭大字阅读" : "开启大字阅读";
    }
    function enableReader() {
      removeReader = ctx.registerMessageDecoration({
        roles: ["assistant"],
        render({ container, message }) {
          if (!message.text) return;
          const details = node("details");
          const summary = node("summary", "大字阅读", "cursor:pointer;font-size:14px;padding:6px 0");
          const body = node("div", "", "white-space:pre-wrap;overflow-wrap:anywhere;user-select:text;font-size:20px;line-height:1.85;max-width:48em;padding:12px 0");
          const text = message.text;
          // Render literal text only on expansion. Never parse markup from a reply.
          details.addEventListener("toggle", () => { body.textContent = details.open ? text : ""; });
          details.append(summary, body);
          container.append(details);
        },
      });
    }
    if (typeof ctx.registerMessageDecoration === "function" && ctx.storage.get("largeReading", false) === true) {
      enableReader();
    }
    function toggleReader() {
      if (typeof ctx.registerMessageDecoration !== "function") {
        return notify("此版本不支持消息下方的大字阅读，请更新 Connect。", "warn");
      }
      if (removeReader) {
        removeReader();
        removeReader = null;
      } else {
        enableReader();
      }
      ctx.storage.set("largeReading", Boolean(removeReader));
      notify(removeReader ? "已开启。点回复下方的「大字阅读」即可展开。" : "已关闭大字阅读。");
    }

    let saving = false;
    async function exportChat() {
      if (saving) return notify("正在处理导出，请稍候。");
      if (!host.currentSession || !ctx.ask || !ctx.call) return notify("请更新 Connect 后再导出。", "warn");
      const localId = () => {
        const chat = host.currentSession();
        return chat?.hostId === "local" && !chat.remote ? chat.id : "";
      };
      const id = localId();
      if (!id) return notify("请先打开一条已有消息的本机会话。", "warn");
      saving = true;
      try {
        const answer = await ctx.ask({
          title: "导出当前会话为 Markdown？",
          message: "Connect 会在本机保存会话。内容可能包含隐私，请在分享前检查文件。",
          options: [{ value: "save", label: "导出到本机" }, { value: "cancel", label: "取消" }],
        });
        if (ctx.disposed || answer?.value !== "save") return;
        if (localId() !== id) return notify("当前会话已切换，请重新选择导出。", "warn");
        const file = await ctx.call("/export-markdown", { session_id: id });
        notify(file?.path ? `Markdown 已保存到 ${file.path}` : "已完成导出。", "success");
      } catch {
        // A bridge timeout cannot cancel a pending export. Avoid automatic retries.
        notify("无法确认导出结果。请先检查本地文件，再决定是否重试。", "error");
      } finally {
        saving = false;
      }
    }

    async function tools(insertText) {
      if (!ctx.ask) return notify("请使用 /lbread 或 /lbexport。");
      const options = [
        { value: "read", label: readingLabel() },
        { value: "export", label: "导出本机会话" },
        { value: "cancel", label: "关闭" },
      ];
      if (insertText) options.unshift({ value: "test", label: "插入测试句" });
      const answer = await ctx.ask({
        title: "LinkBridge 工具",
        message: insertText ? "测试句只会放入输入框。发送会消耗少量额度。" : "使用 /lbread 切换阅读模式，或用 /lbexport 导出会话。",
        options,
      });
      if (ctx.disposed) return;
      if (answer?.value === "read") toggleReader();
      if (answer?.value === "export") return exportChat();
      if (answer?.value === "test" && insertText && !insertText("请只回复你好，不要操作文件。")) {
        notify("没有找到输入框，请先打开对话。", "warn");
      }
    }

    ctx.registerCommand({ name: "lb", description: "打开 LinkBridge 工具", run: (_args, editor) => tools(editor?.insertText) });
    ctx.registerCommand({ name: "lbread", description: "切换大字阅读", run: toggleReader });
    ctx.registerCommand({ name: "lbexport", description: "将当前本机会话导出为 Markdown", run: exportChat });
  });
})();
