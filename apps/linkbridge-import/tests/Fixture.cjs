// Local web-export fixture only. Do not accept caller-supplied credentials.
const crypto = require("node:crypto")
const fs = require("node:fs")
const write = (file, text) => fs.writeFileSync(file, text, { flag: "wx" })
const levels = "none minimal low medium high xhigh max ultra".split(" ")
const models = ["gpt-6.1-sol", "gpt-6.2-astra"].map((model, i) => ({
  model, contextWindow: (i + 1) * 64000, reasoningLevels: levels.slice(2),
  defaultReasoningLevel: i ? "ultra" : "low"
}))
const data = {
  version: 1, createdAt: Math.floor(Date.now() / 1000), endpoint: "https://linkbridgecloud.com",
  apiEndpoint: "https://api.linkbridgecloud.com", providerName: "LinkBridge Cloud",
  apiKey: "demo-only-no-real-access-000", model: models[0].model, transport: "http", models
}
function packet(stem, data) {
const secret = crypto.randomBytes(64)
const mask = crypto.randomBytes(64)
const iv = crypto.randomBytes(16)
const encrypt = crypto.createCipheriv("aes-256-cbc", secret.subarray(0, 32), iv)
const body = Buffer.concat([iv, encrypt.update(JSON.stringify(data), "utf8"), encrypt.final()])
const mac = crypto.createHmac("sha256", secret.subarray(32)).update("LBC1").update(body).digest()
const content = "LBC1." + Buffer.concat([body, mac]).toString("base64")
const share = mask.map((b, i) => b ^ secret[i]).toString("base64url")
write(stem+".quick", "linkbridgeconnect://import/v1/" + share + "\nLBCQ1." + mask.toString("base64url") + "." + content + "\n")
write(stem+".lbc", content)
write(stem+".fixture-code", "LBC1-" + secret.toString("base64url"))
}
packet("synthetic",data)
const ids=["claude-sonnet-4-6","claude-opus-4-7","claude-haiku-4-5-20251001"]
const desktop={...data, version:2,target:"claude-desktop",model:ids[1],models:ids.map(model=>({model}))}
packet("desktop",desktop)
packet("expired-desktop",{...desktop,createdAt:desktop.createdAt-3600})
packet("wrong-target",{...data,target:"claude-desktop"})
packet("wrong-origin",{...desktop,apiEndpoint:"https://invalid.example"})
packet("wrong-id",{...desktop,models:[...desktop.models,{model:"other-alias"}]})
packet("wrong-transport",{...desktop,transport:"websocket"})
write("desktop-models.json",JSON.stringify({object:"list",data:[...ids,"other-alias","claude-opus-","claude-sonnet-4-6[1m]",ids[0]].map(id=>({id}))}))
write("test-manifest.json", JSON.stringify({
  models: models.map((m, index) => ({
    slug: m.model, display_name: m.model, visibility: "list", supported_in_api: true,
    context_window: m.contextWindow, default_reasoning_level: "medium",
    supported_reasoning_levels: levels.slice().reverse().map(effort => ({effort, description: effort})),
    shell_type: "unified_exec",
    // 同一目录内，站点生成的模型使用指令模板，旧模型仍使用独立字段。
    ...(index === 0
      ? { model_messages: { instructions_template: "Synthetic template" } }
      : { base_instructions: "Synthetic test only" }),
    truncation_policy: {mode: "tokens", limit: 10000}
  }))
}))
