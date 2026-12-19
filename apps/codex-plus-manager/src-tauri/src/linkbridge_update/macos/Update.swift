// SPDX-License-Identifier: AGPL-3.0-only
// 沿用 Codex++ 的只读挂载、准备后批准、退出后复核和失败恢复流程。
// 仅接收同一应用发来的更新。签名清单由主程序验证，助手重新核对私有副本。
import AppKit
import CryptoKit
import Darwin
import Foundation

private let fm = FileManager.default
private let appName = "LinkBridge Connect.app"
private let appID = "com.linkbridgecloud.connect"
private let executable = "Contents/MacOS/LinkBridgeConnect"
private let importer = "Contents/Helpers/LinkBridge Import.app"

struct Failure: Error {
    let message: String
    init(_ text: String) { message = text }
}

func check(_ valid: Bool, _ message: String) throws {
    if !valid { throw Failure(message) }
}

private func versionParts(_ value: String, full: Bool = true) throws -> [Int] {
    let fields = value.components(separatedBy: ".")
    try check((full ? 3...3 : 1...3).contains(fields.count), "版本信息无效。")
    var result = [0, 0, 0]
    for (index, field) in fields.enumerated() {
        guard let n = Int(field), n >= 0, String(n) == field else { throw Failure("版本信息无效。") }
        result[index] = n
    }
    return result
}

// 仅运行系统工具。参数单独传递，不经 shell，不调用开发工具或移除隔离属性。
@discardableResult
private func run(_ path: String, _ args: [String], timeout: TimeInterval = 45,
                 capture: Bool = false) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: path)
    process.arguments = args
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    let pipe = Pipe()
    if capture { process.standardError = pipe } else { process.standardError = FileHandle.nullDevice }
    try process.run()
    let end = ProcessInfo.processInfo.systemUptime + timeout
    while process.isRunning && ProcessInfo.processInfo.systemUptime < end {
        Thread.sleep(forTimeInterval: 0.05)
    }
    if process.isRunning {
        process.terminate()
        throw Failure("准备更新超时，请稍后重试。")
    }
    try check(process.terminationStatus == 0, "未能验证或复制安装包，请检查应用签名和磁盘空间。")
    return capture ? String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) : ""
}

private func hash(_ path: URL) throws -> String {
    let handle = try FileHandle(forReadingFrom: path)
    defer { try? handle.close() }
    var state = SHA256()
    while let block = try handle.read(upToCount: 1024 * 1024), !block.isEmpty {
        state.update(data: block)
    }
    return state.finalize().map { String(format: "%02x", $0) }.joined()
}

private func checkSpace(for source: URL, in destination: URL) throws {
    var required = 32 * 1024 * 1024
    let sourceInfo = try source.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .isSymbolicLinkKey])
    try check(sourceInfo.isSymbolicLink == false, "安装包路径不受支持。")
    if sourceInfo.isDirectory == true {
        guard let items = fm.enumerator(at: source, includingPropertiesForKeys: [.fileSizeKey]) else {
            throw Failure("无法读取安装包。")
        }
        for case let item as URL in items {
            let info = try item.resourceValues(forKeys: [.fileSizeKey])
            required += info.fileSize ?? 0
        }
    } else {
        required += sourceInfo.fileSize ?? 0
    }
    let volume = try fm.attributesOfFileSystem(forPath: destination.path)
    if let free = volume[.systemFreeSize] as? NSNumber {
        try check(free.int64Value >= Int64(required), "安装磁盘空间不足，请释放空间后重试。")
    }
}

private func validateBinary(_ file: URL) throws {
    try check(fm.isExecutableFile(atPath: file.path), "缺少应用程序组件。")
    let stream = try FileHandle(forReadingFrom: file)
    defer { try? stream.close() }
    // 发行版为 lipo 生成的 Universal 2，直接读取 FAT 头，用户无需安装 Xcode。
    let data = [UInt8](try stream.read(upToCount: 72) ?? Data())
    try check(data.count >= 72, "应用程序组件损坏。")
    func word(_ index: Int) -> UInt32 {
        data[index..<(index + 4)].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }
    let magic = word(0)
    try check((magic == 0xcafebabe || magic == 0xcafebabf) && word(4) == 2, "更新包不是 Mac 通用版。")
    let cpus = Set([word(8), word(magic == 0xcafebabe ? 28 : 40)])
    try check(cpus == Set<UInt32>([0x01000007, 0x0100000c]), "更新包架构不匹配。")
}

func validateBundle(_ app: URL, version: String) throws -> String {
    let attrs = try fm.attributesOfItem(atPath: app.path)
    try check((attrs[.type] as? FileAttributeType) == .typeDirectory, "应用目录无效。")
    guard let all = fm.enumerator(at: app, includingPropertiesForKeys: [.isSymbolicLinkKey]) else {
        throw Failure("无法检查应用目录。")
    }
    for case let file as URL in all {
        let info = try file.resourceValues(forKeys: [.isSymbolicLinkKey])
        try check(info.isSymbolicLink == false, "应用包含不受支持的符号链接。")
    }
    for (bundle, id, name, binary) in [
        (app, appID, "LinkBridge Connect", "LinkBridgeConnect"),
        (app.appendingPathComponent(importer), appID + ".import", "LinkBridge Import", "LinkBridgeImport")
    ] {
        let plist = try Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))
        let value = try PropertyListSerialization.propertyList(from: plist, options: [], format: nil)
        guard let info = value as? [String: Any],
              info["CFBundleIdentifier"] as? String == id,
              info["CFBundleExecutable"] as? String == binary,
              info["CFBundleName"] as? String == name,
              info["CFBundlePackageType"] as? String == "APPL",
              info["CFBundleShortVersionString"] as? String == version,
              info["CFBundleVersion"] as? String == version,
              let minimum = info["LSMinimumSystemVersion"] as? String else {
            throw Failure("安装包与 LinkBridge Connect 或目标版本不匹配。")
        }
        if id == appID {
            try check(info["CodexPlusUnifiedApp"] as? Bool == true, "安装包结构不受支持。")
        }
        let os = try versionParts(minimum, full: false)
        let requirements = OperatingSystemVersion(majorVersion: os[0], minorVersion: os[1], patchVersion: os[2])
        try check(ProcessInfo.processInfo.isOperatingSystemAtLeast(requirements), "更新需要 macOS \(minimum) 或以上版本。")
        try validateBinary(bundle.appendingPathComponent("Contents/MacOS/" + binary))
    }
    try validateBinary(app.appendingPathComponent(importer + "/Contents/MacOS/LinkBridgeToml"))
    try validateBinary(app.appendingPathComponent("Contents/Helpers/LinkBridgeUpdate"))
    try run("/usr/bin/codesign", ["--verify", "--deep", "--strict", "--all-architectures", app.path])
    let metadata = try run("/usr/bin/codesign", ["--display", "--verbose=2", app.path], capture: true)
    guard let team = metadata.components(separatedBy: "\n").first(where: { $0.hasPrefix("TeamIdentifier=") }) else {
        throw Failure("无法确认应用的签名身份。")
    }
    return team
}

private func idle() throws {
    let active = NSRunningApplication.runningApplications(withBundleIdentifier: appID + ".import")
    try check(active.allSatisfy { $0.isTerminated }, "请关闭配置导入窗口，再更新 LinkBridge Connect。")
}

private func swap(_ a: URL, _ b: URL) throws {
    // APFS/HFS+ 同一卷内原子交换，不支持交换的卷保持原样。
    let result = a.path.withCString { old in
        b.path.withCString { new in renamex_np(old, new, UInt32(RENAME_SWAP)) }
    }
    try check(result == 0, "无法替换应用。请检查应用所在磁盘的格式和写入权限。")
}

final class Transaction {
    let installed: URL
    let work: URL
    private let old: String
    private let next: String
    private let lock: Int32
    private let original: NSNumber
    private var preserve = false
    private var staged: URL { work.appendingPathComponent(appName) }

    init(installed: URL, current: String, next: String) throws {
        self.installed = installed
        self.old = current
        self.next = next
        let previous = try versionParts(current)
        let target = try versionParts(next)
        try check(previous.lexicographicallyPrecedes(target), "请选择更高版本的正式安装包。")
        try check(installed.lastPathComponent == appName && !installed.path.hasPrefix("/Volumes/")
            && !installed.pathComponents.contains("AppTranslocation"), "请先将应用拖入应用程序，推出安装盘再更新。")
        guard let inode = try fm.attributesOfItem(atPath: installed.path)[.systemFileNumber] as? NSNumber else {
            throw Failure("无法识别原应用。")
        }
        original = inode
        let folder = installed.deletingLastPathComponent().appendingPathComponent(".linkbridge-update-" + UUID().uuidString)
        work = folder
        let descriptor = open(installed.appendingPathComponent("Contents/Info.plist").path,
                              O_RDONLY | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
        try check(descriptor >= 0, "更新已在进行，或无法访问当前应用。")
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            close(descriptor)
            throw Failure("安装位置不可写。请在有权限的应用程序目录中运行 Connect。")
        }
        lock = descriptor
    }

    deinit {
        close(lock)
        // 只清理自己新建的私有事务目录。恢复受阻时必须保留旧应用。
        if !preserve { try? fm.removeItem(at: work) }
    }

    private func verifyOld() throws -> String {
        let attributes = try fm.attributesOfItem(atPath: installed.path)
        try check((attributes[.systemFileNumber] as? NSNumber)?.isEqual(to: original) == true,
                  "安装位置已经变化，已停止更新。")
        return try validateBundle(installed, version: old)
    }

    private func verifyNew(_ source: URL) throws {
        let team = try verifyOld()
        let nextTeam = try validateBundle(source, version: next)
        try check(team == "TeamIdentifier=not set" || team == nextTeam, "应用签名团队不匹配。")
    }

    func prepare(image: URL, sha256: String) throws {
        let privateImage = work.appendingPathComponent("update.dmg")
        try checkSpace(for: image, in: work)
        try fm.copyItem(at: image, to: privateImage)
        try check(try hash(privateImage) == sha256, "安装包校验失败，请重新下载。")
        let mount = work.appendingPathComponent("mount")
        try fm.createDirectory(at: mount, withIntermediateDirectories: false)
        try run("/usr/bin/hdiutil", ["attach", "-readonly", "-nobrowse", "-noautoopen",
                                     "-mountpoint", mount.path, privateImage.path], timeout: 90)
        var mounted = true
        defer {
            if mounted {
                do { try run("/usr/bin/hdiutil", ["detach", mount.path]) }
                catch { preserve = true }
            }
        }
        let app = mount.appendingPathComponent(appName)
        try verifyNew(app)
        try checkSpace(for: app, in: work)
        try run("/usr/bin/ditto", [app.path, staged.path], timeout: 90)
        try run("/usr/bin/hdiutil", ["detach", mount.path])
        mounted = false
        try verifyNew(staged)
    }

    func commit(start: (URL) throws -> Void) throws {
        try verifyNew(staged)
        try swap(installed, staged)
        preserve = true
        do {
            _ = try validateBundle(installed, version: next)
            try start(installed)
            preserve = false
        } catch {
            do { try swap(installed, staged) }
            catch { throw Failure("更新失败，旧版已保留在 \(work.path)。") }
            preserve = false
            throw Failure("新版启动失败，已恢复原版本。")
        }
    }
}

#if !CONNECT_UPDATE_TESTS
private func managerRunning(_ app: URL) -> Bool {
    NSRunningApplication.runningApplications(withBundleIdentifier: appID).contains { candidate in
        candidate.processIdentifier != getpid() && !candidate.isTerminated
            && candidate.executableURL?.resolvingSymlinksInPath().path == app.appendingPathComponent(executable).path
    }
}

private func startManager(_ app: URL) throws {
    // 精确打开原安装位置，不通过 Bundle ID 查找，避免误启动另一份副本。
    try run("/usr/bin/open", [app.path], timeout: 30)
    for _ in 0..<200 {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        if managerRunning(app) {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 2))
            if managerRunning(app) { return }
        }
    }
    throw Failure("应用未成功启动。")
}

private func report(_ text: String) {
    FileHandle.standardOutput.write(Data((text + "\n").utf8))
}

@main
struct UpdateHelper {
    static func main() {
        let args = CommandLine.arguments
        let pid = getppid()
        // 仅允许本应用的主进程调用，安装路径不来自外部参数。
        guard args.count == 5, pid > 1,
              let parent = NSRunningApplication(processIdentifier: pid), parent.bundleIdentifier == appID,
              let app = parent.bundleURL?.resolvingSymlinksInPath(),
              parent.executableURL?.resolvingSymlinksInPath().path == app.appendingPathComponent(executable).path,
              URL(fileURLWithPath: args[0]).resolvingSymlinksInPath().path == app.appendingPathComponent("Contents/Helpers/LinkBridgeUpdate").path,
              args[1].hasPrefix("/"), args[3].utf8.count == 64 else {
            report("ERROR 请从已安装的 LinkBridge Connect 中启动更新。")
            exit(2)
        }
        var approved = false
        do {
            try idle()
            let tx = try Transaction(installed: app, current: args[4], next: args[2])
            try tx.prepare(image: URL(fileURLWithPath: args[1]), sha256: args[3])
            try idle()
            report("READY")
            guard FileHandle.standardInput.readData(ofLength: 1) == Data([89]) else { return }
            approved = true
            for _ in 0..<300 {
                if getppid() != pid { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
            try check(getppid() != pid && !managerRunning(app), "Connect 尚未完全退出，请退出后重试。")
            try idle()
            try tx.commit(start: startManager)
        } catch {
            let message = (error as? Failure)?.message ?? "更新未完成，请检查安装目录的写入权限及可用空间。"
            if !approved {
                report("ERROR " + message)
            } else {
                if !managerRunning(app), (try? validateBundle(app, version: args[4])) != nil {
                    try? startManager(app)
                }
                let application = NSApplication.shared
                application.setActivationPolicy(.accessory)
                application.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "LinkBridge Connect 更新未完成"
                alert.informativeText = message
                alert.runModal()
            }
            exit(1)
        }
    }
}
#endif
