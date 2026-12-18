import AppKit
import CoreServices
import Security
import Foundation

@MainActor
func dialog(_ title: String, _ text: String, _ buttons: [String] = ["好"], accessory: NSView? = nil) -> Int {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = text
    for button in buttons { alert.addButton(withTitle: button) }
    if buttons.count > 1 { alert.buttons.last?.keyEquivalent = "\u{1b}" }
    if let accessory = accessory {
        alert.accessoryView = accessory
        if let input = accessory as? NSTextField { alert.window.initialFirstResponder = input }
    }
    return alert.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
}

@MainActor
final class Picker: NSObject, NSSearchFieldDelegate {
    private let layout = NSView(frame: NSRect(x: 0, y: 0, width: 525, height: 356))
    private let scroll = NSScrollView(frame: NSRect(x: 0, y: 75, width: 525, height: 199))
    private let document = NSView()
    private let search = NSSearchField(frame: NSRect(x: 0, y: 280, width: 237, height: 25))
    private let primary = NSPopUpButton(frame: NSRect(x: 75, y: 313, width: 293, height: 29), pullsDown: false)
    private let transport = NSPopUpButton(frame: NSRect(x: 378, y: 313, width: 147, height: 29), pullsDown: false)
    private let remember = NSButton(checkboxWithTitle: "加密记住此连接", target: nil, action: nil)
    private let alias = NSTextField(frame: NSRect(x: 75, y: 35, width: 298, height: 24))
    private let count = NSTextField(labelWithString: "")
    private var models: [Choice]
    private let key: String
    private let claude: Bool

    init(_ rows: [Choice], key: String, prior: Profile?, claude: Bool) {
        self.models = rows
        self.key = key
        self.claude = claude
        super.init()
        let model = NSTextField(labelWithString: claude ? "首项模型" : "默认模型")
        model.frame = NSRect(x: 0, y: 319, width: 74, height: 20)
        transport.addItems(withTitles: ["HTTP", "WebSocket"])
        transport.selectItem(at: prior?.transport == "websocket" ? 1 : 0)
        let label = NSTextField(labelWithString: "连接名称")
        label.frame = NSRect(x: 0, y: 37, width: 74, height: 20)
        alias.stringValue = prior?.name ?? "LinkBridge · " + String(key.suffix(4))
        remember.frame = NSRect(x: 382, y: 35, width: 143, height: 25)
        remember.state = .off
        search.placeholderString = "搜索可用模型"
        search.delegate = self
        let all = NSButton(title: "选前 64 个", target: self, action: #selector(selectAll))
        all.frame = NSRect(x: 243, y: 278, width: 110, height: 29)
        let clear = NSButton(title: "清空", target: self, action: #selector(clearAll))
        clear.frame = NSRect(x: 350, y: 278, width: 71, height: 29)
        count.frame = NSRect(x: 428, y: 283, width: 96, height: 19)
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let note = NSTextField(labelWithString: claude ? "首项模型排在列表开头。导入后，可在 Claude Desktop 中切换模型。"
                                                        : "右侧为起始推理强度。导入后，可在 Codex 内切换模型和可用档位。")
        note.frame = NSRect(x: 0, y: 3, width: 525, height: 22)
        note.textColor = .secondaryLabelColor
        let views: [NSView] = [model, primary, transport, label, alias, remember, scroll, count, search, all, clear, note]
        for view in views { layout.addSubview(view) }
        if claude {
            transport.isHidden = true
            alias.isHidden = true
            remember.isHidden = true
            label.isHidden = true
            primary.frame.size.width = 440
        }
        refresh(preferred: prior?.model)
    }

    func controlTextDidChange(_ obj: Notification) { render() }

    @objc private func selectAll() {
        for index in models.indices { models[index].selected = index < 64 }
        refresh()
    }
    @objc private func clearAll() {
        for index in models.indices { models[index].selected = false }
        refresh()
    }
    @objc private func changed(_ sender: NSButton) {
        let offset = scroll.contentView.bounds.origin
        models[sender.tag].selected = sender.state == .on
        refresh()
        scroll.contentView.scroll(to: offset)
    }
    @objc private func strength(_ sender: NSPopUpButton) {
        models[sender.tag].model.defaultReasoningLevel = sender.titleOfSelectedItem ?? ""
    }

    private func refresh(preferred: String? = nil) {
        let selected = models.filter(\.selected).map { $0.model.model }
        let old = preferred ?? primary.titleOfSelectedItem
        primary.removeAllItems()
        primary.addItems(withTitles: selected)
        if let name = old, selected.contains(name) { primary.selectItem(withTitle: name) }
        count.stringValue = "已选 \(selected.count) / 64"
        render()
    }
    private func render() {
        document.subviews.forEach { $0.removeFromSuperview() }
        let filtered = models.indices.filter { search.stringValue.isEmpty || models[$0].model.model.localizedCaseInsensitiveContains(search.stringValue) }
        let height = max(CGFloat(filtered.count * 35), scroll.contentSize.height)
        document.frame = NSRect(x: 0, y: 0, width: 495, height: height)
        for (i, index) in filtered.enumerated() {
            let item = models[index]
            let y = height - CGFloat((i + 1) * 35)
            let check = NSButton(checkboxWithTitle: item.model.model, target: self, action: #selector(changed(_:)))
            check.frame = NSRect(x: 9, y: y + 4, width: 284, height: 26)
            check.toolTip = item.model.model
            check.tag = index
            check.isEnabled = item.selected || primary.numberOfItems < 64
            check.state = item.selected ? .on : .off
            document.addSubview(check)
            if let window = item.model.contextWindow {
                let context = NSTextField(labelWithString: "\(window)")
                context.frame = NSRect(x: 297, y: y + 7, width: 86, height: 20)
                context.textColor = .secondaryLabelColor
                document.addSubview(context)
            }
            if !item.model.reasoningLevels.isEmpty {
                let choices = NSPopUpButton(frame: NSRect(x: 384, y: y + 3, width: 106, height: 27), pullsDown: false)
                choices.addItems(withTitles: item.model.reasoningLevels)
                choices.selectItem(withTitle: item.model.defaultReasoningLevel)
                choices.target = self
                choices.action = #selector(strength(_:))
                choices.tag = index
                choices.isEnabled = item.selected
                document.addSubview(choices)
            }
        }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: max(0, height - scroll.contentSize.height)))
    }

    func choose() -> (Profile, [Choice], Bool)? {
        while dialog(claude ? "核对 Claude Desktop 模型" : "核对 Codex 模型", "线路  api.linkbridgecloud.com     ·     供应商  LinkBridge Cloud",
                     ["预览配置", "取消"], accessory: layout) == 0 {
            let profile = Profile(name: alias.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
                                  key: key, model: primary.titleOfSelectedItem ?? "",
                                  transport: transport.indexOfSelectedItem == 1 ? "websocket" : "http",
                                  models: models.filter(\.selected).map(\.model))
            do {
                try profile.validate(claude: claude)
                return (profile, models, remember.state == .on)
            } catch { _ = dialog("请检查选择", (error as? Issue)?.message ?? Issue.selection.message) }
        }
        return nil
    }
}

enum WebAssociation {
    static let scheme = "linkbridgeconnect"
    static let identifier = "com.linkbridgecloud.connect.import"
    enum Owner { case current, otherCopy, foreign, unknown }

    static func temporary(_ bundle: URL) -> Bool {
        let location = bundle.resolvingSymlinksInPath()
        return location.pathComponents.contains("AppTranslocation")
            || location.path.hasPrefix("/Volumes/LinkBridge Connect")
            || (try? location.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
    }

    // Launch Services 可能返回不同拼写的路径，不能仅按字符串判断，也不能信任同标识的另一份应用。
    static func sameBundle(_ lhs: URL, _ rhs: URL) -> Bool {
        guard lhs.isFileURL, rhs.isFileURL else { return false }
        var a = stat(), b = stat()
        return lstat(lhs.resolvingSymlinksInPath().path, &a) == 0
            && lstat(rhs.resolvingSymlinksInPath().path, &b) == 0
            && (a.st_mode & S_IFMT) == S_IFDIR && a.st_dev == b.st_dev && a.st_ino == b.st_ino
    }

    static func owner(_ bundle: URL, resolved: URL?, identifier id: String?) -> Owner {
        if let id = id, id != identifier { return .foreign }
        guard let resolved = resolved else { return .unknown }
        if sameBundle(bundle, resolved) { return .current }
        return id == identifier ? .otherCopy : .foreign
    }

    @MainActor static func read(_ bundle: URL) -> Owner {
        let workspace = NSWorkspace.shared
        if let app = workspace.urlForApplication(toOpen: URL(string: Package.prefix)!) {
            return owner(bundle, resolved: app, identifier: Bundle(url: app)?.bundleIdentifier)
        }
        // 系统暂未按 URL 返回应用时，仍要同时核实默认处理器标识和它对应的安装位置。
        let id = LSCopyDefaultHandlerForURLScheme(scheme as CFString)?.takeRetainedValue() as String?
        let app = id == identifier ? workspace.urlForApplication(withBundleIdentifier: identifier) : nil
        return owner(bundle, resolved: app, identifier: id)
    }

    @MainActor static func activate(_ bundle: URL, read: () -> Owner, register: () -> Bool,
                                    choose: () async throws -> Void, pause: () async throws -> Void) async throws {
        try require(!temporary(bundle), Issue("请退出 Connect，把应用从磁盘映像拖到「应用程序」，推出安装盘后从「应用程序」重新打开。"))
        let conflict = Issue("已有其他应用处理此协议。请先核对协议关联，或直接使用密钥导入。")
        switch read() {
        case .current: return
        case .foreign: throw conflict
        default: break
        }
        try require(register(), Issue("无法注册网页导入，请将应用移入「应用程序」后再试。"))
        switch read() {
        case .current: return
        case .foreign: throw conflict
        default: break
        }
        do { try await choose() }
        catch { throw Issue("系统未完成网页导入授权。请允许使用 LinkBridge Connect 打开链接，或改用密钥导入。") }
        // setDefaultApplication 完成与 Launch Services 查询结果刷新并非同步；只等候，不重复申请授权。
        for attempt in 0...20 {
            switch read() {
            case .current: return
            case .foreign: throw conflict
            case .otherCopy where attempt == 20:
                throw Issue("系统仍指向另一个 Connect 副本。请退出旧版、推出安装盘，再从「应用程序」打开最新版。")
            default: break
            }
            if attempt < 20 { try await pause() }
        }
        throw Issue("系统尚未确认网页导入关联。请从「应用程序」重新打开 Connect，或改用密钥导入。")
    }
}

// 助手可能正在处理启用命令，先保留一个请求。后续仍要校验本机授权和加密数据。
struct IncomingLink {
    private(set) var uri: String?

    mutating func receive(_ urls: [URL], action: String?) -> Bool {
        guard action != "--disable", urls.count == 1, uri == nil else { return false }
        let value = urls[0].absoluteString
        guard value.utf8.count == Package.prefix.utf8.count + 86,
              value.prefix(Package.prefix.count).lowercased() == Package.prefix else { return false }
        uri = value
        return true
    }
}

@MainActor
final class ImportDelegate: NSObject, NSApplicationDelegate {
    let store: Store
    let desktop: ClaudeDesktop
    let action: String?
    private var incoming = IncomingLink()
    private var busy = false
    private var ready = false
    private var request: URLSessionDataTask?
    private var cancelled = false
    private var marker: URL { store.vault.root.appendingPathComponent("web-enabled-v1") }
    private var bundle: URL { Bundle.main.bundleURL.standardizedFileURL }

    init(store: Store, desktop: ClaudeDesktop, action: String?) {
        self.store = store
        self.desktop = desktop
        self.action = action
    }

    func enabled() -> Bool {
        guard let data = try? Files.read(marker, limit: 4096), data == Data(bundle.path.utf8),
              !WebAssociation.temporary(bundle) else { return false }
        return WebAssociation.read(bundle) == .current
    }

    private func website(_ enable: Bool) async throws {
        if !enable {
            try store.vault.locked {
                if let old = try Files.read(marker, limit: 4096) { try Files.replace(marker, with: nil, expected: old) }
            }
            return
        }
        if !enabled() {
            guard dialog("允许从 LinkBridge Cloud 网页导入？",
                         "启用后，网页可以唤起本机 Connect。助手会读取配套剪贴板数据并验证本站模型，确认后才会写入所选的 Codex 或 Claude Desktop。",
                         ["允许并打开工作台", "取消"]) == 0 else { exit(0) }
            let app = bundle
            try await WebAssociation.activate(app, read: { WebAssociation.read(app) },
                register: { LSRegisterURL(app as CFURL, true) == noErr },
                choose: { try await NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: WebAssociation.scheme) },
                pause: { try await Task.sleep(nanoseconds: 100_000_000) })
            try store.vault.locked {
                try Files.replace(marker, with: Data(bundle.path.utf8), expected: Files.read(marker, limit: 4096))
            }
        }
        try require(enabled() && NSWorkspace.shared.open(URL(string: origin + "/dashboard")!),
                    Issue("工作台未能打开，请确认默认浏览器。"))
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard incoming.receive(urls, action: action) else { return }
        if ready { launch() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        ready = true
        if action != nil || incoming.uri != nil { launch() }
        else {
            // Launch Services 可能在 didFinishLaunching 后才派送 openURLs。
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if !self.busy { exit(0) } }
        }
    }

    private func launch() {
        guard !busy else { return }
        busy = true
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            do {
                switch action {
                case "--web": try await website(true)
                case "--disable": try await website(false)
                case "--key":
                    let target = dialog("选择应用", "密钥仅用于所选应用。", ["Codex", "Claude Desktop", "取消"])
                    if [0, 1].contains(target), let key = secret("使用 API 密钥", "只向 api.linkbridgecloud.com 请求模型列表。输入或粘贴本站密钥。") {
                        try await configure(key: key, forClaude: target == 1)
                    }
                case "--profiles": try await profiles()
                case "--restore-claude":
                    guard let id = try desktop.status().undo else { throw Issue("暂无可恢复的 Claude 配置，或文件已被其他程序改动。") }
                    if dialog("恢复上次 Claude Desktop 配置？", "请先完全退出 Claude Desktop。之后有改动的配置不会被覆盖。", ["恢复", "取消"]) == 0 {
                        try desktop.undo(id)
                        _ = dialog("已恢复", "请重新打开 Claude Desktop。")
                    }
                case "--restore":
                    guard let id = try store.status().undo else { throw Issue("暂无可恢复的导入记录。") }
                    if dialog("恢复上次导入前的配置？", "之后有改动的配置不会被覆盖。已保存的连接仍会保留。", ["恢复", "取消"]) == 0 {
                        try store.undo(id)
                        _ = dialog("已恢复", "请完全退出并重新打开 Codex。")
                    }
                case "--file": try await fromFile()
                default: break
                }
                if let uri = incoming.uri {
                    guard enabled() else {
                        throw Issue("网页导入尚未启用。请在 LinkBridge Connect 首页启用后重新操作。")
                    }
                    let package = try Package.quick(uri) { NSPasteboard.general.string(forType: .string) }
                    try await configure(key: package.apiKey, prior: package.profile, package: package)
                }
                exit(0)
            } catch {
                _ = dialog("未能完成操作", (error as? Issue)?.message ?? Issue.storage.message)
                exit(action == "--web" || action == "--disable" ? 4 : 1)
            }
        }
    }

    private func secret(_ title: String, _ message: String) -> String? {
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 26))
        let choice = dialog(title, message, ["继续", "取消"], accessory: field)
        defer { field.stringValue = "" }
        return choice == 0 ? field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    private func fromFile() async throws {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.resolvesAliases = false
        panel.title = "选择本站导出的 .lbc 文件"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.isFileURL, url.pathExtension.lowercased() == "lbc",
              let data = try Files.read(url, limit: maxPackage) else { throw Issue.invalid }
        if let code = secret("解锁加密配置", "请粘贴下载文件时网页提供的完整 LBC1- 解锁码。") {
            let p = try Package.file(data, code: code)
            try await configure(key: p.apiKey, prior: p.profile, package: p)
        }
    }

    @objc private func cancelFetch() {
        cancelled = true
        request?.cancel()
    }

    private func fetch(_ key: String, prior: Profile? = nil, claude: Bool = false) async throws -> [Choice] {
        try checkKey(key)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 86), styleMask: [.titled], backing: .buffered, defer: false)
        panel.title = "LinkBridge Connect"
        let text = NSTextField(labelWithString: "正在核对可用模型…")
        text.frame = NSRect(x: 24, y: 31, width: 220, height: 22)
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelFetch))
        cancel.frame = NSRect(x: 237, y: 27, width: 78, height: 30)
        panel.contentView?.addSubview(text)
        panel.contentView?.addSubview(cancel)
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil); request = nil }
        cancelled = false
        let data: Data? = await withCheckedContinuation { continuation in
            request = ModelRequest { continuation.resume(returning: $0) }.fetch(key, claude: claude)
        }
        // 拒绝重定向、错误状态或超大响应也会触发 URLSession 的取消回调。
        if cancelled { exit(0) }
        guard let data = data else { throw Issue.network }
        if claude { return try Catalog.desktop(data, key: key, prior: prior) }
        return try Catalog.parse(data, key: key, prior: prior)
    }

    private func configure(key: String, prior: Profile? = nil, package: Package? = nil, forClaude: Bool = false) async throws {
        let claude = package?.claude ?? forClaude
        let rows = try await fetch(key, prior: prior, claude: claude)
        try package?.checkTime()
        let picker = Picker(rows, key: key, prior: prior, claude: claude)
        while let (profile, selected, remember) = picker.choose() {
            try package?.checkTime()
            if claude {
                let preview = try desktop.preview(profile)
                let details = """
                供应商  LinkBridge Cloud   ·   HTTP
                首项模型  \(profile.model)   ·   共 \(profile.models.count) 个模型

                请先完全退出 Claude Desktop。应用会加密备份原设置，并切换到第三方网关模式。密钥将以明文保存在 Claude-3p 的网关档案，请勿分享该文件。
                """
                let result = dialog("将设置应用到 Claude Desktop？", details, ["应用到 Claude Desktop", "返回修改", "取消"])
                if result == 1 { continue }
                guard result == 0 else { return }
                try package?.checkTime()
                try desktop.apply(preview)
                _ = dialog("已写入 Claude Desktop 配置", "请完全退出再重新打开 Claude Desktop，进入 Code 或 Cowork 选择模型。")
                return
            }
            let plan = try store.preview(profile, choices: selected)
            let details = """
            供应商  LinkBridge Cloud
            默认模型  \(profile.model)   ·   \(profile.transport.uppercased())
            选中模型  \(profile.models.count) 个，保留可用推理档位

            \(store.config.path)

            将在此配置中保存密钥，接管模型与推理设置。原配置用本机钥匙串加密备份。不会修改 auth.json。
            """
            let result = dialog("将设置应用到 Codex？", details, ["应用到 Codex", "返回修改", "取消"])
            if result == 1 { continue }
            guard result == 0 else { return }
            try package?.checkTime()
            try store.apply(plan)
            var summary = plan.unchanged ? "配置已经一致，无需重复写入。" : "请完全退出再打开 Codex，然后在模型菜单切换模型和推理强度。"
            if remember {
                do { try store.vault.profiles(save: profile); summary += "\n已在这台 Mac 上加密记住此连接。" }
                catch { summary += "\n配置已生效，但无法记住连接。请检查钥匙串和存储权限。" }
            }
            _ = dialog("已应用到 Codex", summary)
            return
        }
    }

    private func profiles() async throws {
        while true {
            let saved = try store.vault.profiles()
            if saved.isEmpty { _ = dialog("暂无已保存连接", "导入时勾选「加密记住此连接」，以后可以在这里切换。"); return }
            let menu = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 400, height: 28), pullsDown: false)
            for (i, profile) in saved.enumerated() {
                menu.addItem(withTitle: "\(i+1). \(profile.name) · \(profile.model) · \(profile.models.count) 个模型")
            }
            let action = dialog("已保存连接", "请选择要切换、检测或移除的连接。", ["切换连接", "检测连接", "移除", "关闭"], accessory: menu)
            guard saved.indices.contains(menu.indexOfSelectedItem) else { return }
            let selected = saved[menu.indexOfSelectedItem]
            switch action {
            case 0: try await configure(key: selected.key, prior: selected); return
            case 1:
                let models = try await fetch(selected.key)
                _ = dialog("验证通过", "返回 \(models.count) 个可用模型，未发送对话。")
            case 2:
                if dialog("移除此记录？", "已应用的配置和网站密钥仍会保留。", ["移除", "取消"]) == 0 {
                    try store.vault.profiles(remove: selected)
                }
            default: return
            }
        }
    }
}

#if !IMPORT_TESTS
@main
struct Application {
    @MainActor static func main() {
        _ = umask(0o077)
        signal(SIGPIPE, SIG_IGN)
        let args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn_") }
        let command = args.first
        guard args.count <= 1, command == nil || ["--status", "--key", "--file", "--profiles", "--web", "--restore", "--restore-claude", "--disable"].contains(command!) else { exit(2) }
        let env = ProcessInfo.processInfo.environment
        let sandbox = env["CODEX_PLUS_TEST_SANDBOX"]
        let profile: URL
        if let marker = sandbox {
            guard command == "--status", marker.hasPrefix("/"), let home = env["HOME"],
                  URL(fileURLWithPath: home).standardizedFileURL.path.hasPrefix(URL(fileURLWithPath: marker).standardizedFileURL.path + "/")
            else { exit(2) }
            profile = URL(fileURLWithPath: home)
        } else { profile = FileManager.default.homeDirectoryForCurrentUser }
        var home = profile.appendingPathComponent(".codex")
        if sandbox == nil, let override = env["CODEX_HOME"], !override.isEmpty {
            guard override.hasPrefix("/") else { exit(3) }
            home = URL(fileURLWithPath: override).standardizedFileURL
        }
        guard let bin = Bundle.main.executableURL else { exit(3) }
        let store = Store(home: home, state: profile.appendingPathComponent("Library/Application Support/LinkBridgeCloud/Connect/Import"),
                          tool: bin.deletingLastPathComponent().appendingPathComponent("LinkBridgeToml"))
        let desktop = ClaudeDesktop(support: profile.appendingPathComponent("Library/Application Support"), vault: store.vault)
        let delegate = ImportDelegate(store: store, desktop: desktop, action: command)
        if command == "--status" {
            // 后台状态查询不得弹出钥匙串解锁界面，或输出模型名、路径、凭据。
            _ = SecKeychainSetUserInteractionAllowed(false)
            let status = try? store.status()
            let claude = try? desktop.status()
            let active = claude?.active ?? false, undo = claude?.undo != nil
            let extra = active || undo ? ",\"claudeActive\":\(active),\"canUndoClaude\":\(undo)" : ""
            let web = sandbox == nil && delegate.enabled()
            let available = FileManager.default.isExecutableFile(atPath: store.tool.path)
            let json = "{\"webEnabled\":\(web),\"active\":\(status?.active ?? false),\"canUndo\":\(status?.undo != nil),\"available\":\(available)\(extra)}"
            FileHandle.standardOutput.write(Data(json.utf8))
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
#endif
