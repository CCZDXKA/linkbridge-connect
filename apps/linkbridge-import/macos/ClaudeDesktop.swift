import Foundation
import Darwin

// Desktop reads its own 3P configuration, not Claude Code's ~/.claude/settings.json.
final class ClaudeDesktop {
    static let id = "19f25cf0-e714-4b7f-a9bd-6c62636c6f75"
    static let name = "LinkBridge Cloud"
    let vault: Vault
    let paths: [URL]
    let history, pending: URL
    private let purpose: String
    private let limit = 2 * 1024 * 1024
    private let occupied = Issue("Claude 桌面配置格式异常或同名档案已被修改。已保留原文件。")
    private let incomplete = Issue("上次 Claude 导入未完成。请退出 Claude，检查配置文件权限后重试。")

    init(support: URL, vault: Vault) {
        self.vault = vault
        let three = support.appendingPathComponent("Claude-3p")
        let library = three.appendingPathComponent("configLibrary")
        paths = [library.appendingPathComponent(Self.id + ".json"),
                 library.appendingPathComponent("_meta.json"),
                 three.appendingPathComponent("claude_desktop_config.json"),
                 support.appendingPathComponent("Claude/claude_desktop_config.json")]
        purpose = "claude-desktop-v1-" + digest(Data(support.path.utf8))
        history = vault.root.appendingPathComponent(purpose + ".enc")
        pending = vault.root.appendingPathComponent(purpose + ".pending")
    }

    struct Preview {
        let previous: UUID?
        let original, edited: [Data?]
        var unchanged: Bool { original == edited }
    }
    private struct Record: Codable {
        var id = UUID()
        let before: [Data?]
        let after: [String?]
        let undoable: Bool
        func matches(_ data: [Data?]) -> Bool { data.map { $0.map(digest) } == after }
    }

    private func read() throws -> [Data?] {
        try paths.map { try Files.read($0, limit: limit) }
    }
    private func decode(_ data: Data) throws -> Record {
        let record = try vault.open(Record.self, data: data, purpose: purpose)
        try require(record.before.count == paths.count && record.after.count == paths.count, .vault)
        return record
    }
    private func parse(_ data: Data?) throws -> Row {
        guard let data = data else { return [:] }
        guard let json = try? JSONSerialization.jsonObject(with: data), let row = json as? Row else { throw occupied }
        return row
    }
    private func entries(_ meta: Row) throws -> [Row] {
        if meta["entries"] == nil { return [] }
        guard let rows = meta["entries"] as? [Row] else { throw occupied }
        return rows
    }
    private func encode(_ row: Row) throws -> Data {
        let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys, .withoutEscapingSlashes])
        try require(data.count <= limit, .storage)
        return data
    }
    private func mode(_ data: Data?) throws -> Data {
        var row = try parse(data)
        row["deploymentMode"] = "3p"
        return try encode(row)
    }
    private func meta(_ data: Data?) throws -> Data {
        var row = try parse(data)
        var list = try entries(row)
        let ours = list.filter { $0["id"] as? String == Self.id }
        try require(ours.count <= 1 && ours.allSatisfy { $0["name"] as? String == Self.name }, occupied)
        if ours.isEmpty { list.append(["id": Self.id, "name": Self.name]) }
        row["appliedId"] = Self.id
        row["entries"] = list
        return try encode(row)
    }
    func status() throws -> (active: Bool, undo: UUID?) {
        guard FileManager.default.fileExists(atPath: vault.root.path) else { return (false, nil) }
        return try vault.locked(create: false) {
            guard let bytes = try Files.read(pending) ?? Files.read(history) else { return (false, nil) }
            let record = try decode(bytes)
            let data = try read()
            let undo = record.undoable && record.matches(data) ? record.id : nil
            guard let profile = data[0], digest(profile) == record.after[0] else { return (false, undo) }
            let metadata = try parse(data[1])
            guard metadata["appliedId"] as? String == Self.id,
                  try entries(metadata).contains(where: { $0["id"] as? String == Self.id && $0["name"] as? String == Self.name }),
                  try parse(data[2])["deploymentMode"] as? String == "3p",
                  try parse(data[3])["deploymentMode"] as? String == "3p" else { return (false, undo) }
            return (true, undo)
        }
    }

    func preview(_ profile: Profile) throws -> Preview {
        try profile.validate(claude: true)
        return try vault.locked {
            let prior = try recover()
            let current = try read()
            if let bytes = current[0] { try require(prior?.after[0] == digest(bytes), occupied) }
            let names = [profile.model] + profile.models.map(\.model).filter { $0 != profile.model }
            let gateway: Row = ["inferenceProvider": "gateway", "inferenceGatewayBaseUrl": apiOrigin,
                                "inferenceGatewayApiKey": profile.key, "inferenceGatewayAuthScheme": "bearer",
                                "inferenceModels": names]
            let next: [Data?] = try [encode(gateway), meta(current[1]), mode(current[2]), mode(current[3])]
            return Preview(previous: prior?.id, original: current, edited: next)
        }
    }

    private func publish() throws {
        try require(rename(pending.path, history.path) == 0, .storage)
    }
    private func rollback(_ record: Record, encrypted: Data) throws {
        let now = try read()
        var complete = true
        for index in paths.indices.reversed() where now[index] != record.before[index] {
            guard now[index].map(digest) == record.after[index] else { complete = false; continue }
            do { try Files.replace(paths[index], with: record.before[index], expected: now[index]) }
            catch { complete = false }
        }
        try require(complete, incomplete)
        try require(try read() == record.before, incomplete)
        try Files.replace(pending, with: nil, expected: encrypted)
    }
    private func recover() throws -> Record? {
        if let bytes = try Files.read(pending) {
            let record = try decode(bytes)
            if try record.matches(read()) { try publish() }
            else { try rollback(record, encrypted: bytes) }
        }
        return try Files.read(history).map(decode)
    }
    #if IMPORT_TESTS
    var failAt: Int?
    #endif
    private func commit(_ before: [Data?], _ after: [Data?], undoable: Bool) throws {
        let record = Record(before: before, after: after.map { $0.map(digest) }, undoable: undoable)
        let encrypted = try vault.seal(record, purpose: purpose)
        try require(encrypted.count <= maxCatalog, .vault)
        try Files.replace(pending, with: encrypted, expected: nil)
        do {
            for index in paths.indices where before[index] != after[index] {
                #if IMPORT_TESTS
                if index == failAt { throw Issue.storage }
                #endif
                try Files.replace(paths[index], with: after[index], expected: before[index])
            }
            try require(try read() == after, .conflict)
            try publish()
        } catch {
            do { try rollback(record, encrypted: encrypted) } catch { throw incomplete }
            throw error
        }
    }
    func apply(_ plan: Preview) throws {
        try vault.locked {
            try require(try recover()?.id == plan.previous, .conflict)
            try require(try read() == plan.original, .conflict)
            if !plan.unchanged { try commit(plan.original, plan.edited, undoable: true) }
        }
    }
    func undo(_ id: UUID) throws {
        try vault.locked {
            guard let record = try recover(), record.undoable, record.id == id else { throw Issue.conflict }
            let now = try read()
            try require(record.matches(now), .conflict)
            try commit(now, record.before, undoable: false)
        }
    }
}
