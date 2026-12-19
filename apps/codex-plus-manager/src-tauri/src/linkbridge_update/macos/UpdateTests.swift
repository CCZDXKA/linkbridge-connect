// SPDX-License-Identifier: AGPL-3.0-only
// 只在 CI 隔离目录测试交换和回滚，禁止安装到用户的应用目录。
import AppKit
import Foundation

#if CONNECT_PARENT_FIXTURE
// 在隔离旧版的主程序位置运行，验证实际助手能认出调用方。关闭批准管道，禁止安装。
@main
struct ParentFixture {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 4, ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true",
              let root = ProcessInfo.processInfo.environment["RUNNER_TEMP"],
              Bundle.main.bundleURL.resolvingSymlinksInPath().path.hasPrefix(URL(fileURLWithPath: root)
                  .resolvingSymlinksInPath().path + "/lb-update.") else { exit(3) }
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.finishLaunching()
        let child = Process()
        child.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/LinkBridgeUpdate")
        child.arguments = [args[1], args[2], args[3], "0.0.1"]
        let input = Pipe()
        let output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        try child.run()
        let response = output.fileHandleForReading.availableData
        try input.fileHandleForWriting.close()
        child.waitUntilExit()
        print("Update helper replied:", String(decoding: response, as: UTF8.self))
        guard response == Data("READY\n".utf8), child.terminationStatus == 0 else { exit(4) }
        print("PASS native update handshake and cancellation")
    }
}
#else

private func reject(_ title: String, _ action: () throws -> Void) throws {
    do { try action() }
    catch is Failure {
        print("PASS refused \(title)")
        return
    }
    throw Failure("Unexpected success: \(title)")
}

@main
struct UpdateTests {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 5, ProcessInfo.processInfo.environment["GITHUB_ACTIONS"] == "true" else {
            throw Failure("Only use the hosted CI fixture.")
        }
        let root = URL(fileURLWithPath: args[1]).resolvingSymlinksInPath()
        let box = URL(fileURLWithPath: ProcessInfo.processInfo.environment["RUNNER_TEMP"] ?? "/invalid").resolvingSymlinksInPath()
        try check(root.deletingLastPathComponent().path == box.path && root.lastPathComponent.hasPrefix("lb-update."),
                  "Not a private test root.")
        let image = URL(fileURLWithPath: args[2])
        let version = args[3]
        let app = root.appendingPathComponent("LinkBridge Connect.app")
        let old = "0.0.1"
        _ = try validateBundle(app, version: old)
        try reject("same version") { _ = try Transaction(installed: app, current: old, next: old) }
        try reject("downgrade") { _ = try Transaction(installed: app, current: version, next: old) }
        try reject("invalid version") { _ = try Transaction(installed: app, current: old, next: "../3.0.0") }
        try reject("wrong target version") { _ = try validateBundle(app, version: version) }
        let info = app.appendingPathComponent("Contents/Info.plist")
        let original = try Data(contentsOf: info)
        var metadata = try PropertyListSerialization.propertyList(from: original, options: [], format: nil) as! [String: Any]
        metadata["CFBundleIdentifier"] = "com.bigpizzav3.codexplusplus"
        try PropertyListSerialization.data(fromPropertyList: metadata, format: .xml, options: 0).write(to: info)
        try reject("upstream Codex++ identity") { _ = try validateBundle(app, version: old) }
        try original.write(to: info)
        let docs = app.appendingPathComponent("Contents/Resources/LINKBRIDGE.md")
        let originalDocs = try Data(contentsOf: docs)
        try Data("modified".utf8).write(to: docs)
        try reject("broken signature") { _ = try validateBundle(app, version: old) }
        try originalDocs.write(to: docs)
        try reject("incorrect package digest") {
            let bad = try Transaction(installed: app, current: old, next: version)
            try bad.prepare(image: image, sha256: String(repeating: "0", count: 64))
        }
        let tx = try Transaction(installed: app, current: old, next: version)
        try tx.prepare(image: image, sha256: args[4])
        _ = try validateBundle(app, version: old)
        var reachedLaunch = false
        try reject("failed launch") {
            try tx.commit { installed in
                _ = try validateBundle(installed, version: version)
                reachedLaunch = true
                throw Failure("simulated launch failure")
            }
        }
        try check(reachedLaunch, "No swap before simulated launch.")
        _ = try validateBundle(app, version: old)
        print("PASS old app restored after launch failure")
        try tx.commit { _ = try validateBundle($0, version: version) }
        _ = try validateBundle(app, version: version)
        print("PASS real release DMG installed in the isolated test root")
    }
}
#endif
