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
