import Foundation
import Darwin
import CryptoKit
import Security

func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

enum Files {
    // 只接受本机普通目录。拒绝跟随链接，读取时再用已打开的文件描述符核对类型。
    static func check(_ directory: URL) throws {
        try require(directory.path.hasPrefix("/") && directory.path != "/", .storage)
        var current = URL(fileURLWithPath: "/", isDirectory: true)
        // Foundation 的路径标准化可能把 /private/var 折回系统符号链接 /var。
        // 直接逐段 lstat 调用方传入的路径；不能先解析再检查，否则会漏过用户链接。
        for component in directory.pathComponents.dropFirst() {
            try require(component != "." && component != "..", .storage)
            current.appendPathComponent(component, isDirectory: true)
            var st = stat()
            if lstat(current.path, &st) != 0 {
                try require(errno == ENOENT, .storage)
                current.deleteLastPathComponent()
                break
            }
            try require((st.st_mode & S_IFMT) == S_IFDIR, .storage)
        }
        try require(try current.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == true, .storage)
    }

    static func mkdir(_ directory: URL) throws {
        try check(directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try check(directory)
    }

    static func read(_ url: URL, limit: Int = maxCatalog) throws -> Data? {
        try check(url.deletingLastPathComponent())
        let fd = Darwin.open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        if fd < 0 {
            try require(errno == ENOENT, .storage)
            return nil
        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var st = stat()
        try require(fstat(fd, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG &&
                    st.st_nlink == 1 && st.st_size >= 0 && st.st_size <= limit, .storage)
        var data = Data()
        while let chunk = try file.read(upToCount: min(64 * 1024, limit + 1 - data.count)), !chunk.isEmpty {
            data.append(chunk)
            try require(data.count <= limit, .storage)
        }
        try require(data.count == st.st_size, .storage)
        return data
    }

    static func replace(_ url: URL, with data: Data?, expected: Data?) throws {
        let dir = url.deletingLastPathComponent()
        try mkdir(dir)
        guard let data = data else {
            let disk = try read(url)
            try require(expected != nil && disk == expected, .conflict)
            try require(unlink(url.path) == 0, .storage)
            return
        }
        let tmp = dir.appendingPathComponent(".linkbridge-" + UUID().uuidString)
        let fd = Darwin.open(tmp.path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
        try require(fd >= 0, .storage)
        var staged = true
        defer { if staged { _ = unlink(tmp.path) } }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try file.write(contentsOf: data)
        try file.synchronize()
        try file.close()
        try require(try read(url) == expected, .conflict)
        if expected == nil {
            try require(renamex_np(tmp.path, url.path, UInt32(RENAME_EXCL)) == 0, .conflict)
        } else {
            try require(rename(tmp.path, url.path) == 0, .storage)
        }
        staged = false
    }
}

// 钥匙串仅存此用户的随机主密钥。备份、连接列表分别绑定用途和路径，避免跨目录替换。
final class Vault {
    let root: URL
    #if IMPORT_TESTS
    private let testKey = SymmetricKey(size: .bits256)
    #endif

    init(root: URL) { self.root = root }

    func locked<T>(create: Bool = true, _ work: () throws -> T) throws -> T {
        if create { try Files.mkdir(root) } else { try Files.check(root) }
        // Darwin 上只对私有普通文件加锁，避免依赖文件系统是否支持目录锁。
        let lock = root.appendingPathComponent(".connect-import.lock")
        let mode = (create ? (O_RDWR | O_CREAT) : O_RDONLY) | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK
        let fd = Darwin.open(lock.path, mode, 0o600)
        try require(fd >= 0, .storage)
        defer { Darwin.close(fd) }
        var info = stat()
        try require(fstat(fd, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG &&
                    info.st_nlink == 1 && info.st_uid == geteuid(), .storage)
        try require(flock(fd, LOCK_EX | LOCK_NB) == 0, Issue("另一处正在处理设置，请稍后重试。"))
        defer { _ = flock(fd, LOCK_UN) }
        return try work()
    }

    private func master(create: Bool) throws -> SymmetricKey {
        #if IMPORT_TESTS
        return testKey
        #else
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.linkbridgecloud.connect.import",
            kSecAttrAccount as String: "local-backups-v1",
            kSecAttrSynchronizable as String: false
        ]
        var get = query
        get[kSecReturnData as String] = true
        get[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(get as CFDictionary, &value)
        if status == errSecSuccess, let data = value as? Data, data.count == 32 { return SymmetricKey(data: data) }
        try require(status == errSecItemNotFound && create, .vault)
        let key = SymmetricKey(size: .bits256)
        var add = query
        add[kSecAttrLabel as String] = "LinkBridge Connect · 本机加密备份"
        add[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        try require(SecItemAdd(add as CFDictionary, nil) == errSecSuccess, .vault)
        return key
        #endif
    }

    func seal<T: Encodable>(_ value: T, purpose: String) throws -> Data {
        let data = try JSONEncoder().encode(value)
        guard let result = try AES.GCM.seal(data, using: master(create: true),
                authenticating: Data(purpose.utf8)).combined else { throw Issue.vault }
        return result
    }

    func open<T: Decodable>(_ type: T.Type, data: Data, purpose: String) throws -> T {
        do {
            let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: master(create: false),
                                         authenticating: Data(purpose.utf8))
            return try JSONDecoder().decode(type, from: plain)
        } catch { throw Issue.vault }
    }

    @discardableResult
    func profiles(save: Profile? = nil, remove: Profile? = nil) throws -> [Profile] {
        try locked {
            let url = root.appendingPathComponent("profiles.v1.enc")
            let old = try Files.read(url)
            var list = try old.map { try open([Profile].self, data: $0, purpose: "profiles-v1") } ?? []
            try require(list.count <= 64, .vault)
            for item in list { try item.validate() }
            if let save = save {
                try save.validate()
                list.removeAll { $0.key == save.key }
                list.insert(save, at: 0)
                try require(list.count <= 64, Issue("最多记住 64 个连接，请先移除一个。"))
            } else if let remove = remove {
                try require(list.contains(remove), .conflict)
                list.removeAll { $0 == remove }
            } else { return list }
            let next = try seal(list, purpose: "profiles-v1")
            try require(next.count <= maxCatalog, .vault)
            try Files.replace(url, with: next, expected: old)
            return list
        }
    }
}

struct Transformation: Decodable {
    let previous, current, priorCatalog, updated, error: String?
    let active: Bool?
}

struct Journal: Codable {
    var id = UUID()
    var provider, catalog, before, after, priorProvider, priorCatalog: String?
    var original: Data?
    var undoable = false
    var createdCatalog = false
}

struct Plan {
    let original: Data?
    let updated: Data
    let catalog: Data
    let journal: Journal
    let previous: UUID?
    var unchanged: Bool { original == updated }
}

final class Store {
    let home, config, tool, history, pending: URL
    let vault: Vault
    let purpose: String
    let maxConfig = 2 * 1024 * 1024

    init(home: URL, state: URL, tool: URL) {
        self.home = home
        config = home.appendingPathComponent("config.toml")
        self.tool = tool
        vault = Vault(root: state)
        purpose = "codex-v1-" + digest(Data(home.path.utf8))
        history = state.appendingPathComponent(purpose + ".enc")
        pending = state.appendingPathComponent(purpose + ".pending")
    }

    // Rust 组件只收标准输入，不接触磁盘和网络，密钥不会经 argv 或日志传递。
    private func transform(_ source: Data?, profile: Profile? = nil, catalog: URL? = nil) throws -> Transformation {
        guard let text = String(data: source ?? Data(), encoding: .utf8) else { throw Issue.storage }
        var request: [String: String] = ["source": text]
        if let p = profile, let catalog = catalog {
            request["key"] = p.key
            request["model"] = p.model
            request["transport"] = p.transport
            request["catalog"] = catalog.path
        }
        let input = try JSONEncoder().encode(request)
        let process = Process()
        let stdin = Pipe(), stdout = Pipe()
        process.executableURL = tool
        process.environment = [:]
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        try process.run()
        let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: stop)
        defer { stop.cancel() }
        try stdin.fileHandleForWriting.write(contentsOf: input)
        try stdin.fileHandleForWriting.close()
        let response = try stdout.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        try require(process.terminationStatus == 0, Issue("无法使用随附的 TOML 组件。"))
        let result = try JSONDecoder().decode(Transformation.self, from: response)
        try require(result.error != "profile", Issue("当前 Codex 档案覆盖了模型设置，请先取消该档案的模型覆盖。"))
        try require(result.error == nil, Issue("现有 config.toml 格式不受支持，已保留原文件。"))
        return result
    }

    private func path(_ hash: String) throws -> URL {
        try require(hash.range(of: #"\A[a-f0-9]{64}\z"#, options: .regularExpression) != nil, .vault)
        return home.appendingPathComponent("linkbridge-cloud/models-" + String(hash.prefix(32)) + ".json")
    }

    @discardableResult
    private func verify(_ hash: String) throws -> Data {
        guard let data = try Files.read(path(hash)), digest(data) == hash else { throw Issue.conflict }
        return data
    }

    private func journal(_ data: Data) throws -> Journal {
        let value = try vault.open(Journal.self, data: data, purpose: purpose)
        try require(!value.undoable || value.before == value.original.map(digest), .vault)
        return value
    }

    private func publish() throws {
        try require(rename(pending.path, history.path) == 0, .storage)
    }

    private func load(_ source: Data?, recover: Bool) throws -> Journal? {
        if let data = try Files.read(pending) {
            let next = try journal(data)
            if source.map(digest) == next.after {
                if recover { try publish() }
                return next
            }
            try require(source.map(digest) == next.before, .conflict)
            if recover {
                if next.createdCatalog, let hash = next.catalog,
                   let orphan = try Files.read(path(hash)) {
                    try require(digest(orphan) == hash, .conflict)
                    try Files.replace(path(hash), with: nil, expected: orphan)
                }
                try Files.replace(pending, with: nil, expected: data)
            }
        }
        return try Files.read(history).map(journal)
    }

    func status() throws -> (active: Bool, undo: UUID?) {
        guard FileManager.default.fileExists(atPath: vault.root.path) else { return (false, nil) }
        return try vault.locked(create: false) {
            let source = try Files.read(config, limit: maxConfig)
            guard let state = try load(source, recover: false) else { return (false, nil) }
            var active = false
            if let hash = state.catalog, let current = try? transform(source), current.active == true,
               current.previous.map({ digest(Data($0.utf8)) }) == state.provider,
               current.priorCatalog == (try path(hash)).path, (try? verify(hash)) != nil { active = true }
            return (active, state.undoable ? state.id : nil)
        }
    }

    func preview(_ profile: Profile, choices: [Choice]) throws -> Plan {
        try vault.locked {
            let catalog = try Catalog.render(choices, profile: profile)
            let hash = digest(catalog)
            let source = try Files.read(config, limit: maxConfig)
            let state = try load(source, recover: false)
            let edited = try transform(source, profile: profile, catalog: path(hash))
            let old = edited.previous.map { digest(Data($0.utf8)) }
            try require(old == nil || old == state?.provider, Issue("已有同名供应商或已被手工修改，请先检查 linkbridge_cloud 设置。"))
            guard let text = edited.updated, let current = edited.current else { throw Issue.invalid }
            let updated = Data(text.utf8)
            try require(updated.count <= maxConfig, .storage)
            var beforeCatalog: String?
            if let prior = state?.catalog, edited.priorCatalog == (try path(prior)).path {
                try verify(prior)
                beforeCatalog = prior
            }
            let next = Journal(provider: digest(Data(current.utf8)), catalog: hash,
                                before: source.map(digest), after: digest(updated),
                                priorProvider: old, priorCatalog: beforeCatalog, original: source, undoable: true)
            return Plan(original: source, updated: updated, catalog: catalog, journal: next, previous: state?.id)
        }
    }

    func apply(_ plan: Plan) throws {
        try vault.locked {
            let source = try Files.read(config, limit: maxConfig)
            try require(source == plan.original, .conflict)
            let state = try load(source, recover: true)
            try require(state?.id == plan.previous, .conflict)
            if let hash = plan.journal.priorCatalog { try verify(hash) }
            let hash = digest(plan.catalog)
            let exists = try Files.read(path(hash)) != nil
            if exists {
                try require(state?.catalog == hash || state?.priorCatalog == hash, .conflict)
                try verify(hash)
            }
            if plan.unchanged { try require(exists, .conflict); return }
            var next = plan.journal
            next.createdCatalog = !exists
            try commit(state, next, before: source, after: plan.updated, catalog: exists ? nil : plan.catalog)
        }
    }

    func undo(_ version: UUID) throws {
        try vault.locked {
            let source = try Files.read(config, limit: maxConfig)
            guard let state = try load(source, recover: true), state.id == version, state.undoable,
                  state.after == source.map(digest), let hash = state.catalog else { throw Issue.conflict }
            try verify(hash)
            if let prior = state.priorCatalog { try verify(prior) }
            let next = Journal(provider: state.priorProvider, catalog: state.priorCatalog,
                               before: state.after, after: state.before)
            try commit(state, next, before: source, after: state.original, catalog: nil)
        }
    }

    // 先写入加密的待提交事务，再写不可变模型目录，最后替换配置。被中断时据前后摘要恢复。
    private func commit(_ previous: Journal?, _ next: Journal, before: Data?, after: Data?, catalog: Data?) throws {
        let record = try vault.seal(next, purpose: purpose)
        try Files.replace(pending, with: record, expected: nil)
        if let catalog = catalog { try Files.replace(path(digest(catalog)), with: catalog, expected: nil) }
        if let hash = next.catalog { try verify(hash) }
        try Files.replace(config, with: after, expected: before)
        do { try publish() }
        catch {
            // 配置已生效时，经验证的待提交记录同样可以恢复，留到下次操作时发布。
            let active = try Files.read(config, limit: maxConfig)
            try require(active == after, .conflict)
            try require(try load(active, recover: false)?.id == next.id, .vault)
            return
        }
        for hash in [previous?.catalog, previous?.priorCatalog].compactMap({ $0 })
            where hash != next.catalog && hash != next.priorCatalog {
            // 清理仅限由本助手签名记录且摘要仍一致的旧目录文件；清理失败不改变提交结果。
            if let data = try? verify(hash) { try? Files.replace(path(hash), with: nil, expected: data) }
        }
    }
}
