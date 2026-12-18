import Foundation
import Darwin
import CryptoKit
import CommonCrypto

struct Issue: Error {
    let message: String
    init(_ message: String) { self.message = message }
    #if IMPORT_TESTS
    var check = "explicit"
    #endif
    static let invalid = Issue("配置无效，请从 LinkBridge Cloud 重新导出。")
    static let mismatch = Issue("两份解锁信息不匹配或文件已损坏。请回到网页重新导入，打开应用前不要复制其他内容。")
    static let models = Issue("可用模型或推理强度已变化。请确认密钥所属分组，刷新网页后重新导入。")
    static let selection = Issue("请选择 1 至 64 个模型，默认模型也需要勾选。")
    static let network = Issue("无法连接 LinkBridge Cloud。请检查网络、密钥状态和模型访问权限。")
    static let storage = Issue("无法安全读写本地文件。请检查文件权限、磁盘空间，避免使用符号链接、共享目录和过大的配置文件。")
    static let conflict = Issue("配置或备份已变化，为保护你的改动，本次操作已停止。请重新核对。")
    static let vault = Issue("无法验证本机加密记录。请检查登录钥匙串是否已解锁，并使用原来的 Mac 账户。")
}

func require(_ condition: Bool, _ error: Issue = .invalid, file: StaticString = #fileID, line: UInt = #line) throws {
    guard condition else {
        #if IMPORT_TESTS
        // 只记录代码位置和上次系统调用错误码，不能输出文件路径、密钥、配置或错误正文。
        let lastErrno = errno
        var failure = error
        let component = String(describing: file).split(separator: "/").last ?? "unknown"
        failure.check = "\(component) line \(line) last_errno \(lastErrno)"
        throw failure
        #else
        throw error
        #endif
    }
}

let origin = "https://linkbridgecloud.com"
let apiOrigin = "https://api.linkbridgecloud.com"
let levels = ["none", "minimal", "low", "medium", "high", "xhigh", "max", "ultra"]
let maxCatalog = 16 * 1024 * 1024
let maxPackage = 131072

func validName(_ name: String) -> Bool {
    !name.isEmpty && name.utf16.count <= 100 && name == name.trimmingCharacters(in: .whitespacesAndNewlines)
        && !name.unicodeScalars.contains { scalar in
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator: return true
            default: return scalar == "*" || scalar == "\"" || scalar == "\\"
            }
        }
}

func checkKey(_ key: String) throws {
    try require(key.range(of: #"\A[A-Za-z0-9_-]{16,512}\z"#, options: .regularExpression) != nil,
                Issue("请粘贴在 LinkBridge Cloud 创建的完整 API 密钥。"))
}

func isClaudeModel(_ id: String) -> Bool {
    id.range(of: #"\A(?:anthropic/)?claude-(?:sonnet|opus|haiku|fable)-[A-Za-z0-9][A-Za-z0-9._-]{0,99}\z"#,
             options: .regularExpression) != nil
}

struct ModelRow: Codable, Equatable {
    let model: String
    var contextWindow: Int?
    var reasoningLevels: [String]
    var defaultReasoningLevel: String

    func validate() throws {
        try require(validName(model) && (1...1_000_000_000).contains(contextWindow ?? 1))
        try require(levels.filter(reasoningLevels.contains).count == reasoningLevels.count)
        try require(reasoningLevels.isEmpty ? defaultReasoningLevel.isEmpty : reasoningLevels.contains(defaultReasoningLevel))
    }
}

struct Profile: Codable, Equatable {
    let name, key, model, transport: String
    let models: [ModelRow]

    func validate(claude: Bool = false) throws {
        try checkKey(key)
        try require(!name.isEmpty && name.count <= 100 && !name.contains(key), Issue("请填写 1 到 100 字的连接名称，不要使用密钥作为名称。"))
        try require(transport == "http" || transport == "websocket")
        try require((1...64).contains(models.count) && models.contains { $0.model == model }
                    && Set(models.map(\.model)).count == models.count, .selection)
        if claude {
            try require(transport == "http" && models.allSatisfy { isClaudeModel($0.model) && !$0.model.contains(key)
                && $0.contextWindow == nil && $0.reasoningLevels.isEmpty && $0.defaultReasoningLevel.isEmpty })
        } else {
            for row in models { try row.validate() }
        }
    }
}

struct Package: Decodable {
    let version: Int
    let createdAt: Int64
    let endpoint, apiKey, model, transport: String
    let apiEndpoint, providerName: String?
    let models: [ModelRow]
    var claude: Bool { version == 2 }

    private enum Field: String, CodingKey {
        case version, target, createdAt, endpoint, apiKey, model, transport, apiEndpoint, providerName, models
    }
    private struct DesktopModel: Decodable {
        let model: String
        let contextWindow: Int?
        let reasoningLevels: [String]?
        let defaultReasoningLevel: String?
    }
    init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        version = try fields.decode(Int.self, forKey: .version)
        createdAt = try fields.decode(Int64.self, forKey: .createdAt)
        endpoint = try fields.decode(String.self, forKey: .endpoint)
        apiKey = try fields.decode(String.self, forKey: .apiKey)
        model = try fields.decode(String.self, forKey: .model)
        transport = try fields.decode(String.self, forKey: .transport)
        apiEndpoint = try fields.decodeIfPresent(String.self, forKey: .apiEndpoint)
        providerName = try fields.decodeIfPresent(String.self, forKey: .providerName)
        let target = try fields.decodeIfPresent(String.self, forKey: .target)
        if version == 2 {
            try require(target == "claude-desktop" && transport == "http" && apiEndpoint == apiOrigin && providerName == "LinkBridge Cloud")
            let rows = try fields.decode([DesktopModel].self, forKey: .models)
            try require(rows.allSatisfy { $0.contextWindow == nil && $0.reasoningLevels == nil && $0.defaultReasoningLevel == nil })
            models = rows.map { ModelRow(model: $0.model, contextWindow: nil, reasoningLevels: [], defaultReasoningLevel: "") }
        } else {
            try require(version == 1 && target == nil)
            models = try fields.decode([ModelRow].self, forKey: .models)
        }
    }

    var profile: Profile {
        Profile(name: "LinkBridge · " + String(apiKey.suffix(4)), key: apiKey, model: model,
                transport: transport, models: models)
    }

    func checkTime(_ now: Date = Date()) throws {
        let remaining = Double(createdAt) + 900 - now.timeIntervalSince1970
        try require(remaining > 0 && remaining <= 1020, Issue("配置已过期或设备时间不准，请重新导出并在 15 分钟内完成导入。"))
    }

    static let prefix = "linkbridgeconnect://import/v1/"

    private static func share(_ value: String) throws -> Data {
        try require(value.utf8.count == 86 &&
            value.range(of: #"\A[A-Za-z0-9_-]{85}[AQgw]\z"#, options: .regularExpression) != nil, .mismatch)
        let base64 = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        guard let data = Data(base64Encoded: base64 + "=="), data.count == 64 else { throw Issue.mismatch }
        return data
    }

    static func quick(_ uri: String, clipboard: () -> String?) throws -> Package {
        // 拒绝多余参数、尾斜杠和不规范的分片。只有完成校验的 URL 才可以碰剪贴板。
        try require(uri.utf8.count == prefix.utf8.count + 86 && uri.prefix(prefix.count).lowercased() == prefix)
        var secret = try share(String(uri.dropFirst(prefix.count)))
        defer { secret.resetBytes(in: 0..<64) }
        guard let clip = clipboard(), clip.utf8.count <= maxPackage + 93, clip.hasPrefix("LBCQ1.") else { throw Issue.mismatch }
        let parts = clip.dropFirst(6).split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        try require(parts.count == 2, .mismatch)
        var mask = try share(String(parts[0]))
        defer { mask.resetBytes(in: 0..<64) }
        for i in 0..<64 { secret[i] ^= mask[i] }
        return try decode(String(parts[1]), secret)
    }

    static func file(_ data: Data, code: String) throws -> Package {
        let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard data.count <= maxPackage, let envelope = String(data: data, encoding: .ascii),
              code.hasPrefix("LBC1-") else { throw Issue.invalid }
        var secret = try share(String(code.dropFirst(5)))
        defer { secret.resetBytes(in: 0..<64) }
        return try decode(envelope, secret)
    }

    private static func decode(_ envelope: String, _ secret: Data) throws -> Package {
        guard envelope.utf8.count <= maxPackage, envelope.hasPrefix("LBC1."),
              let packet = Data(base64Encoded: String(envelope.dropFirst(5))), packet.count >= 64,
              packet.count % 16 == 0, packet.base64EncodedString() == String(envelope.dropFirst(5))
        else { throw Issue.mismatch }
        let body = packet.dropLast(32)
        let authenticated = Data("LBC1".utf8) + body
        try require(HMAC<SHA256>.isValidAuthenticationCode(packet.suffix(32), authenticating: authenticated,
                    using: SymmetricKey(data: secret.suffix(32))), .mismatch)
        let capacity = body.count
        var plain = Data(count: capacity)
        defer { plain.resetBytes(in: 0..<capacity) }
        var size = 0
        let status = plain.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            secret.withUnsafeBytes { (key: UnsafeRawBufferPointer) in
                packet.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
                    CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                            key.baseAddress, 32, bytes.baseAddress, bytes.baseAddress!.advanced(by: 16), capacity - 16,
                            out.baseAddress, capacity, &size)
                }
            }
        }
        guard status == kCCSuccess, let result = try? JSONDecoder().decode(Package.self, from: plain.prefix(size)) else { throw Issue.invalid }
        try require(result.endpoint == origin && result.createdAt > 0)
        // 兼容旧版 LBC1，始终使用内置请求地址。
        try require(result.apiEndpoint == nil || result.apiEndpoint == apiOrigin)
        try require(result.providerName == nil || result.providerName == "LinkBridge Cloud")
        try result.checkTime()
        try result.profile.validate(claude: result.claude)
        return result
    }
}

typealias Row = [String: Any]
struct Choice {
    var model: ModelRow
    let entry: Row
    var selected: Bool
}

enum Catalog {
    static func desktop(_ data: Data, key: String, prior: Profile?) throws -> [Choice] {
        try checkKey(key)
        if let prior = prior { try prior.validate(claude: true); try require(prior.key == key) }
        let issue = Issue("未找到所选 Claude 桌面模型。请检查密钥分组和模型权限。使用别名时可在工作台选择 CC Switch。")
        guard data.count <= maxCatalog, let json = try JSONSerialization.jsonObject(with: data) as? Row,
              let entries = json["data"] as? [Any], entries.count <= 1024 else { throw issue }
        var names = Set<String>()
        var choices = [Choice]()
        for item in entries {
            guard let name = (item as? Row)?["id"] as? String,
                  isClaudeModel(name), !name.contains(key), names.insert(name).inserted else { continue }
            let selected = prior?.models.contains { $0.model == name } ?? (choices.count < 64)
            let row = ModelRow(model: name, contextWindow: nil, reasoningLevels: [], defaultReasoningLevel: "")
            choices.append(Choice(model: row, entry: [:], selected: selected))
        }
        try require(!choices.isEmpty, issue)
        if let prior = prior { try require(choices.filter(\.selected).count == prior.models.count, issue) }
        return choices
    }

    static func parse(_ data: Data, key: String, prior: Profile?) throws -> [Choice] {
        try checkKey(key)
        if let prior = prior { try prior.validate(); try require(prior.key == key) }
        guard data.count <= maxCatalog, let json = try JSONSerialization.jsonObject(with: data) as? Row,
              let entries = json["models"] as? [Any], entries.count <= 1024 else { throw Issue.models }
        var names = Set<String>()
        var choices = [Choice]()
        for raw in entries {
            guard var entry = raw as? Row, (entry["visibility"] as? String ?? "list") == "list", entry["supported_in_api"] as? Bool != false,
                  let name = entry["slug"] as? String, validName(name), names.insert(name).inserted else { continue }
            let source = entry["supported_reasoning_levels"] as? [Any] ?? []
            var normalized = [Row]()
            var available = [String]()
            for level in levels {
                guard let raw = source.first(where: { ($0 as? String ?? ($0 as? Row)?["effort"] as? String) == level }) else { continue }
                var option = raw as? Row ?? ["effort": level]
                if !(option["description"] is String) { option["description"] = level }
                normalized.append(option)
                available.append(level)
            }
            if !source.isEmpty && available.isEmpty { continue }
            entry["supported_reasoning_levels"] = normalized
            if (entry["display_name"] as? String ?? "").isEmpty { entry["display_name"] = name }
            // 兼容同一鉴权目录里的新版模板和旧版独立指令，保留模板中的其他信息。
            if entry["base_instructions"] == nil || entry["base_instructions"] is NSNull,
               let template = (entry["model_messages"] as? Row)?["instructions_template"] as? String,
               !template.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                entry["base_instructions"] = template
            }
            try require(entry["base_instructions"] is String && entry["shell_type"] is String &&
                        entry["truncation_policy"] is Row, .models)
            func window(_ key: String) -> Int? {
                guard let n = entry[key] as? Int, (1...1_000_000_000).contains(n) else { return nil }
                return n
            }
            var size = window("context_window")
            if let initial = size, let maximum = window("max_context_window") {
                size = min(initial, maximum)
                entry["context_window"] = size
            }
            let old = prior?.models.first { $0.model == name }
            var effort = entry["default_reasoning_level"] as? String ?? ""
            if !available.contains(effort) { effort = available.contains("medium") ? "medium" : (available.first ?? "") }
            if let initial = old?.defaultReasoningLevel, !initial.isEmpty {
                try require(available.contains(initial), .models)
                effort = initial
            }
            try require(try JSONSerialization.data(withJSONObject: entry).range(of: Data(key.utf8)) == nil, .models)
            let row = ModelRow(model: name, contextWindow: size, reasoningLevels: available, defaultReasoningLevel: effort)
            choices.append(Choice(model: row, entry: entry, selected: prior == nil ? choices.count < 64 : old != nil))
        }
        try require(!choices.isEmpty, .models)
        if let prior = prior { try require(choices.filter(\.selected).count == prior.models.count, .models) }
        return choices
    }

    static func render(_ choices: [Choice], profile: Profile) throws -> Data {
        try profile.validate()
        let selected = choices.filter(\.selected)
        try require(selected.map(\.model) == profile.models, .selection)
        let ordered = selected.filter { $0.model.model == profile.model } + selected.filter { $0.model.model != profile.model }
        let models = ordered.enumerated().map { index, item -> Row in
            var row = item.entry
            row["priority"] = index + 1
            if !item.model.reasoningLevels.isEmpty { row["default_reasoning_level"] = item.model.defaultReasoningLevel }
            if profile.transport == "http" { row["prefer_websockets"] = false }
            return row
        }
        let result = try JSONSerialization.data(withJSONObject: ["models": models], options: .sortedKeys)
        try require(result.count <= maxCatalog && result.range(of: Data(profile.key.utf8)) == nil, .models)
        return result
    }
}

// 不使用共享会话或 cookie，拒绝全部重定向并限制解压后的实际响应大小。
final class ModelRequest: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private var bytes = Data()
    private var approved = false
    private let completion: (Data?) -> Void

    init(_ completion: @escaping (Data?) -> Void) { self.completion = completion }

    func fetch(_ key: String, claude: Bool = false) -> URLSessionDataTask {
        var request = URLRequest(url: URL(string: apiOrigin + (claude ? "/v1/models" : "/v1/models?format=codex"))!)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = 30
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        task.resume()
        return task
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        approved = (response as? HTTPURLResponse)?.statusCode == 200 && response.expectedContentLength <= maxCatalog
        completionHandler(approved ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard bytes.count + data.count <= maxCatalog else { approved = false; dataTask.cancel(); return }
        bytes.append(data)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        completion(error == nil && approved ? bytes : nil)
    }
}
