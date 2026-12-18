#if IMPORT_TESTS
import Foundation

// 不注册用户的协议、不访问剪贴板，以临时目录测试真实文件身份和异步注册流程。
@main
struct AssociationTests {
    @MainActor static func main() async throws {
        let args = CommandLine.arguments
        let env = ProcessInfo.processInfo.environment
        try require(args.count == 2 && args[1] == env["CODEX_PLUS_TEST_SANDBOX"] && env["HOME"] == args[1] + "/home")
        let root = URL(fileURLWithPath: args[1])
        let app = root.appendingPathComponent("Installed.app")
        let alias = root.appendingPathComponent("Alias.app")
        let other = root.appendingPathComponent("Other.app")
        let fm = FileManager.default
        try fm.createDirectory(at: app, withIntermediateDirectories: false)
        try fm.createDirectory(at: other, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: alias, withDestinationURL: app)
        try require(WebAssociation.sameBundle(app, alias))
        try require(!WebAssociation.sameBundle(app, other))
        try require(!WebAssociation.sameBundle(app, root.appendingPathComponent("Missing.app")))
        try require(WebAssociation.temporary(URL(fileURLWithPath: "/Volumes/LinkBridge Connect 1/LinkBridge Connect.app")))
        try require(WebAssociation.temporary(URL(fileURLWithPath: "/private/var/folders/xyz/AppTranslocation/id/d/LinkBridge Connect.app")))
        try require(!WebAssociation.temporary(app))

        let id = WebAssociation.identifier
        try require(WebAssociation.owner(app, resolved: alias, identifier: id) == .current)
        try require(WebAssociation.owner(app, resolved: other, identifier: id) == .otherCopy)
        try require(WebAssociation.owner(app, resolved: other, identifier: "invalid.example") == .foreign)
        try require(WebAssociation.owner(app, resolved: nil, identifier: id) == .unknown)
        try require(WebAssociation.owner(app, resolved: nil, identifier: "invalid.example") == .foreign)
        try require(WebAssociation.owner(app, resolved: nil, identifier: nil) == .unknown)

        // 升级后系统可能仍指向旧副本。仅在确认新版路径已接管后返回成功。
        var resolved = other
        var upgrades = 0
        try await WebAssociation.activate(app, read: {
            WebAssociation.owner(app, resolved: resolved, identifier: id)
        }, register: { upgrades += 1; return true }, choose: {
            resolved = app
        }, pause: { throw Issue.invalid })
        try require(upgrades == 1 && WebAssociation.sameBundle(resolved, app))

        var registrations = 0, selections = 0, waits = 0
        var owner: WebAssociation.Owner = .unknown
        func activate() async throws {
            try await WebAssociation.activate(app, read: { owner }, register: { registrations += 1; return true },
                choose: { selections += 1 }, pause: {
                    waits += 1
                    if waits == 2 { owner = .current }
                })
        }
        try await activate()
        try require(registrations == 1 && selections == 1 && waits == 2)
        try await activate()
        try require(registrations == 1 && selections == 1 && waits == 2)
        owner = .foreign
        do { try await activate(); throw Issue.invalid }
        catch let issue as Issue { try require(issue.message.contains("其他应用")) }
        try require(registrations == 1 && selections == 1 && waits == 2)
        owner = .otherCopy
        do { try await activate(); throw Issue.invalid }
        catch let issue as Issue { try require(issue.message.contains("副本")) }
        try require(registrations == 2 && selections == 2 && waits > 2)
        owner = .unknown
        do { try await activate(); throw Issue.invalid }
        catch let issue as Issue { try require(issue.message.contains("关联")) }
        do {
            try await WebAssociation.activate(app, read: { .unknown }, register: { true },
                choose: { throw Issue.invalid }, pause: { throw Issue.invalid })
            throw Issue.invalid
        } catch let issue as Issue { try require(issue.message.contains("授权")) }

        let url = URL(string: Package.prefix + String(repeating: "A", count: 86))!
        var pending = IncomingLink()
        try require(!pending.receive([url, url], action: "--web"))
        try require(!pending.receive([url], action: "--disable"))
        try require(!pending.receive([URL(string: "https://example.invalid")!], action: nil))
        try require(pending.receive([url], action: "--web"))
        try require(!pending.receive([url], action: "--web"))
        try require(pending.uri == url.absoluteString)
        var cold = IncomingLink()
        try require(cold.receive([url], action: nil))
        print("Web import association and warm/cold URL dispatch tests passed.")
    }
}
#endif
