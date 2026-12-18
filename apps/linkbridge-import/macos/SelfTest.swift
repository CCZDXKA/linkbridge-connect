#if IMPORT_TESTS
import Foundation
import CryptoKit

@main
struct NativeTests {
    static func main() {
        var stage = "sandbox"
        do {
            let args = CommandLine.arguments
            let env = ProcessInfo.processInfo.environment
            try require(args.count == 3 && args[1] == env["CODEX_PLUS_TEST_SANDBOX"] && env["HOME"] == args[1] + "/home")
            let root = URL(fileURLWithPath: args[1])
            let store = Store(home: root.appendingPathComponent("home/.codex"),
                              state: root.appendingPathComponent("home/test-state"), tool: URL(fileURLWithPath: args[2]))
            func fixture(_ file: String) throws -> Data {
                try Data(contentsOf: root.appendingPathComponent("fixtures/" + file))
            }
            func reject(_ test: () throws -> Void) throws {
                do { try test() } catch { return }
                throw Issue.invalid
            }
            stage = "web export and detached code"
            let text = try String(decoding: fixture("synthetic.quick"), as: UTF8.self).split(separator: "\n").map(String.init)
            try require(text.count == 2)
            let packet = try fixture("synthetic.lbc")
            let code = try String(decoding: fixture("synthetic.fixture-code"), as: UTF8.self)
            let file = try Package.file(packet, code: code)
            let web = try Package.quick(text[0]) { text[1] }
            try require(file.profile == web.profile && web.models.count == 2)
            try require(web.apiEndpoint == apiOrigin && web.providerName == "LinkBridge Cloud")
            try reject { try web.checkTime(Date(timeIntervalSince1970: TimeInterval(web.createdAt + 900))) }
            try reject { try web.checkTime(Date(timeIntervalSince1970: TimeInterval(web.createdAt - 121))) }
            var inspected = false
            try reject { _ = try Package.quick(text[0] + "?extra=1") { inspected = true; return text[1] } }
            try require(!inspected)
            try reject { _ = try Package.quick(text[0]) { "irrelevant data" } }
            var tampered = packet
            tampered[16] = tampered[16] == 65 ? 66 : 65
            try reject { _ = try Package.file(tampered, code: code) }

            stage = "Claude Desktop: distinct version, target, provider and authenticated model list"
            let parts = try String(decoding: fixture("desktop.quick"), as: UTF8.self).split(separator: "\n").map(String.init)
            let quick = try Package.quick(parts[0]) { parts[1] }
            let detached = try Package.file(fixture("desktop.lbc"), code: String(decoding: fixture("desktop.fixture-code"), as: UTF8.self))
            try require(quick.claude && detached.claude && quick.profile == detached.profile && !web.claude)
            for bad in ["wrong-target", "wrong-origin", "wrong-id", "wrong-transport"] {
                let bytes = try fixture(bad + ".lbc")
                let pin = try String(decoding: fixture(bad + ".fixture-code"), as: UTF8.self)
                try reject { _ = try Package.file(bytes, code: pin) }
            }
            let choices = try Catalog.desktop(fixture("desktop-models.json"), key: quick.apiKey, prior: quick.profile)
            try require(choices.count == 3 && choices.allSatisfy { $0.selected })
            try reject { _ = try Catalog.desktop(Data(#"{"data":[{"id":"other-alias"}]}"#.utf8), key: quick.apiKey, prior: nil) }
            try reject { _ = try Catalog.desktop(Data(#"{"data":[{"id":"claude-haiku-4-5"}]}"#.utf8), key: quick.apiKey, prior: quick.profile) }
            stage = "Claude Desktop: 3P rollback, profile preservation and isolated restore"
            let desktop = ClaudeDesktop(support: root.appendingPathComponent("home/AppSupport"), vault: store.vault)
            let oldMode = Data(#"{"deploymentMode":"1p","keep":true}"#.utf8)
            let oldMeta = Data(#"{"appliedId":"other","entries":[{"id":"other","name":"Local gateway"}]}"#.utf8)
            try Files.replace(desktop.paths[3], with: oldMode, expected: nil)
            try Files.replace(desktop.paths[1], with: oldMeta, expected: nil)
            let start = try desktop.preview(quick.profile)
            desktop.failAt = 3
            try reject { try desktop.apply(start) }
            try require(try Files.read(desktop.paths[0]) == nil)
            try require(try Files.read(desktop.paths[1]) == oldMeta)
            try require(try Files.read(desktop.paths[2]) == nil)
            try require(try Files.read(desktop.paths[3]) == oldMode)
            desktop.failAt = nil
            try desktop.apply(start)
            guard let gateway = try Files.read(desktop.paths[0]), let metadata = try Files.read(desktop.paths[1]),
                  let row = try JSONSerialization.jsonObject(with: gateway) as? Row,
                  let desktopUndo = try desktop.status().undo else { throw Issue.invalid }
            try require(try desktop.status().active)
            try require(row["inferenceProvider"] as? String == "gateway" && row["inferenceGatewayApiKey"] as? String == quick.apiKey)
            try require(row["inferenceGatewayBaseUrl"] as? String == apiOrigin && (row["inferenceModels"] as? [String])?.first == quick.model)
            let names = String(decoding: metadata, as: UTF8.self)
            try require(names.contains("Local gateway") && names.contains("LinkBridge Cloud"))
            try require(try Files.read(store.config) == nil)
            try require(try desktop.preview(quick.profile).unchanged)
            try Files.replace(desktop.paths[0], with: oldMode, expected: gateway)
            try reject { try desktop.undo(desktopUndo) }
            try reject { _ = try desktop.preview(quick.profile) }
            try Files.replace(desktop.paths[0], with: gateway, expected: oldMode)
            try desktop.undo(desktopUndo)
            try require(try Files.read(desktop.paths[0]) == nil)
            try require(try Files.read(desktop.paths[1]) == oldMeta)
            try require(try Files.read(desktop.paths[3]) == oldMode)
            try require(try Files.read(desktop.history)?.range(of: Data(quick.apiKey.utf8)) == nil)

            stage = "authenticated manifest and reasoning levels"
            let catalog = try fixture("test-manifest.json")
            let p = web.profile
            var models = try Catalog.parse(catalog, key: p.key, prior: p)
            try require(models.count == 2 && models.allSatisfy { $0.selected && $0.model.reasoningLevels == levels })
            try require(models.map { $0.model.defaultReasoningLevel } == ["low", "ultra"])
            let profile = Profile(name: "Synthetic", key: p.key, model: p.model, transport: "http", models: models.map(\.model))
            let rendered = try Catalog.render(models, profile: profile)
            try require(rendered.range(of: Data(p.key.utf8)) == nil)
            let output = try JSONSerialization.jsonObject(with: rendered) as? Row
            let rows = output?["models"] as? [Row]
            try require(rows?.count == 2 && rows?.first?["slug"] as? String == profile.model)
            try require(rows?.first?["base_instructions"] as? String == "Synthetic template")
            try require(rows?.last?["base_instructions"] as? String == "Synthetic test only")
            let mixed = String(decoding: catalog, as: UTF8.self)
            try reject { _ = try Catalog.parse(Data(mixed.replacingOccurrences(of: "instructions_template", with: "unknown").utf8), key: p.key, prior: p) }
            try reject { _ = try Catalog.parse(Data(mixed.replacingOccurrences(of: "Synthetic template", with: p.key).utf8), key: p.key, prior: p) }
            try require(rows?.last?["default_reasoning_level"] as? String == "ultra")
            try require(rows?.first?["prefer_websockets"] as? Bool == false)
            try reject { _ = try Catalog.parse(Data(#"{"models":[]}"#.utf8), key: p.key, prior: p) }
            let incompatible = Profile(name: p.name, key: p.key, model: "missing", transport: p.transport, models: p.models)
            try reject { _ = try Catalog.parse(catalog, key: p.key, prior: incompatible) }

            stage = "vault AES-GCM round trip"
            let cipher = try store.vault.seal(profile, purpose: "a")
            try require(cipher.range(of: Data(p.key.utf8)) == nil)
            try require(try store.vault.open(Profile.self, data: cipher, purpose: "a") == profile)
            stage = "vault rejects mismatched purpose"
            try reject { _ = try store.vault.open(Profile.self, data: cipher, purpose: "b") }
            stage = "vault local directory"
            try Files.mkdir(store.vault.root)
            stage = "vault exclusive lock"
            try store.vault.locked { () }
            stage = "vault encrypted profile save"
            try store.vault.profiles(save: profile)
            stage = "vault encrypted profile read"
            try require(try store.vault.profiles() == [profile])
            stage = "vault encrypted profile remove"
            try require(try store.vault.profiles(remove: profile).isEmpty)

            stage = "preview conflict and first import"
            let original = Data("# keep\nmodel = \"old\"\nmodel_reasoning_effort = \"high\"\n".utf8)
            let edited = original + Data("# edited externally\n".utf8)
            try Files.replace(store.config, with: original, expected: nil)
            let plan = try store.preview(profile, choices: models)
            try require(!plan.unchanged)
            try Files.replace(store.config, with: edited, expected: original)
            try reject { try store.apply(plan) }
            try require(try Files.read(store.config) == edited)
            try Files.replace(store.config, with: original, expected: edited)
            try store.apply(plan)
            guard let active = try Files.read(store.config), let id = try store.status().undo else { throw Issue.invalid }
            try require(try store.status().active)
            let config = String(decoding: active, as: UTF8.self)
            try require(config.contains("name = \"LinkBridge Cloud\"") &&
                        config.contains("base_url = \"https://api.linkbridgecloud.com\""))
            try require(config.contains("linkbridge_cloud") && config.contains("model_catalog_json") &&
                        config.contains("# keep") && !config.contains("model_reasoning_effort"))
            try require(try Files.read(store.history)?.range(of: Data(p.key.utf8)) == nil)
            let noChange = try store.preview(profile, choices: models)
            try require(noChange.unchanged)
            try store.apply(noChange)
            try require(try store.status().undo == id)

            stage = "interrupted commit and safe restore"
            guard let journal = try Files.read(store.history) else { throw Issue.invalid }
            try Files.replace(store.pending, with: journal, expected: nil)
            try Files.replace(store.history, with: nil, expected: journal)
            try require(try store.status().active)
            try store.apply(try store.preview(profile, choices: models))
            try require(try Files.read(store.pending) == nil)
            let revised = active + Data("# local edit\n".utf8)
            try Files.replace(store.config, with: revised, expected: active)
            try reject { try store.undo(id) }
            try require(try Files.read(store.config) == revised)
            try Files.replace(store.config, with: active, expected: revised)
            try store.undo(id)
            try require(try Files.read(store.config) == original)
            try require(try store.status().undo == nil)
            try reject { try store.undo(id) }

            stage = "new installation and WebSocket"
            try Files.replace(store.config, with: nil, expected: original)
            models[0].model.defaultReasoningLevel = "none"
            let ws = Profile(name: "Synthetic WS", key: p.key, model: models[1].model.model, transport: "websocket", models: models.map(\.model))
            let fresh = try store.preview(ws, choices: models)
            try require(String(decoding: fresh.updated, as: UTF8.self).contains("supports_websockets = true"))
            try store.apply(fresh)
            guard let undo = try store.status().undo else { throw Issue.invalid }
            try store.undo(undo)
            try require(try Files.read(store.config) == nil)
            stage = "symlink rejection"
            let target = root.appendingPathComponent("fixtures/synthetic.lbc")
            try FileManager.default.createSymbolicLink(at: store.config, withDestinationURL: target)
            try reject { _ = try store.preview(profile, choices: models) }
            print("PASS native LinkBridge import · fixture, catalog, TOML, rollback and profiles")
        } catch {
            // 不将错误对象、输入或配置写入 CI。
            let code: String
            if let issue = error as? Issue {
                code = issue.check
            } else {
                let native = error as NSError
                let kind = native.domain == NSCocoaErrorDomain ? "Cocoa" :
                    (native.domain == NSPOSIXErrorDomain ? "POSIX" : "other")
                code = "\(kind) \(native.code)"
            }
            print("FAIL native LinkBridge import · " + stage + " · " + code)
            exit(1)
        }
    }
}
#endif
