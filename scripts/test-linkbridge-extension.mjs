import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { runInNewContext } from "node:vm";
import test from "node:test";

test("LinkBridge 命令无需注册侧栏或输入区按钮", async () => {
  const commands = new Map();
  let inserted = "";
  let reader = false;
  const context = {
    storage: { get: () => false, set() {} },
    registerPage: () => assert.fail("重复的侧栏页面"),
    registerComposerAction: () => assert.fail("多余的输入框按钮"),
    registerCommand: ({ name, run }) => commands.set(name, run),
    registerMessageDecoration: () => { reader = true; return () => { reader = false; }; },
    ask: async ({ options }) => options.find(item => item.value === "test"),
    toast() {},
  };
  const file = new URL("../assets/extensions/linkbridge-connect/main.js", import.meta.url);
  const host = { host: "codex", apiVersion: 1, extension: install => install(context) };
  runInNewContext(readFileSync(file,"utf8"), { window: { codexPlus: host } });
  assert.deepEqual([...commands.keys()], ["lb","lbread","lbexport"]);
  await commands.get("lb")("", { insertText(text) { inserted = text; return true; } });
  assert.match(inserted, /你好/);
  commands.get("lbread")();
  assert.equal(reader,true);
  commands.get("lbread")();
  assert.equal(reader,false);
});
