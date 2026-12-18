import Foundation
import Security
#if UNIFIED_DESK
import LocalAuthentication
import CryptoKit
#endif

struct ConnectionSettings: Codable, Equatable {
    #if UNIFIED_DESK
    var endpoint = ""
    #else
    var endpoint = "http://127.0.0.1:9090"
    #endif
    var group = "节点选择"
    var provider = ""
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        defaults.data(forKey: "connection").flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }
    func save() { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "connection") }
    static func normalized(_ raw: String) throws -> String {
        guard let c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(c.scheme ?? ""), let host = c.host, !host.isEmpty,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil,
              c.path == "" || c.path == "/", c.port.map({ (1...65535).contains($0) }) ?? true else { throw APIError.message("请填写控制接口地址，不含网页路径或密钥参数") }
        var clean = c; clean.path = ""; return clean.string!
    }
}

enum MonitorSource: String, CaseIterable, Codable {
    case nikki, metacubexd
    var title: String { self == .nikki ? "Nikki" : "MetaCubeXD" }
}
struct ConnectionProfiles: Codable {
    var selected: MonitorSource = .nikki
    var entries: [String: ConnectionSettings] = [:]
    var dashboards: [String: String] = [:]
    static func load(_ defaults: UserDefaults = .standard) -> Self {
        #if UNIFIED_DESK
        // Never guess the FlClash controller when a prior profile is missing or corrupt.
        if defaults.object(forKey: "connectionProfiles") != nil {
            guard let bytes = defaults.data(forKey: "connectionProfiles"),
                  let profiles = try? JSONDecoder().decode(Self.self, from: bytes) else { return Self() }
            return profiles
        }
        guard let bytes = defaults.data(forKey: "connection"),
              let legacy = try? JSONDecoder().decode(ConnectionSettings.self, from: bytes) else { return Self() }
        return Self(entries: [MonitorSource.nikki.rawValue: legacy])
        #else
        if let data = defaults.data(forKey: "connectionProfiles"), let value = try? JSONDecoder().decode(Self.self, from: data) { return value }
        return Self(entries: [MonitorSource.nikki.rawValue: ConnectionSettings.load(defaults)])
        #endif
    }
    func connection(_ source: MonitorSource) -> ConnectionSettings {
        if let value = entries[source.rawValue] { return value }
        var value = ConnectionSettings(); value.endpoint = ""; return value
    }
    func save(_ defaults: UserDefaults = .standard) {
        defaults.set(try? JSONEncoder().encode(self), forKey: "connectionProfiles")
    }
    static func dashboardURL(_ raw: String) throws -> URL? {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return nil }
        guard let c = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(c.scheme ?? ""), c.host != nil,
              c.user == nil, c.password == nil, c.query == nil,
              c.fragment == nil || c.fragment == "/",
              c.port.map({ (1...65535).contains($0) }) ?? true,
              let url = c.url else { throw APIError.message("请填写不含密钥或账号参数的管理网页地址") }
        return url
    }
}

#if UNIFIED_DESK
/// A choice to attempt one system-authorized read. No keychain data or ACLs are copied.
enum NikkiStartupAccess {
    private static func key(_ source: MonitorSource) -> String {
        "hosted.nikki.readOnLaunch.v1." + source.rawValue
    }

    private static func binding(_ source: MonitorSource, _ endpoint: String) -> Data {
        Data(SHA256.hash(data: Data((source.rawValue + "\n" + endpoint).utf8)))
    }

    private static func matchesSaved(_ source: MonitorSource, _ endpoint: String, _ defaults: UserDefaults) -> Bool {
        guard (try? ConnectionSettings.normalized(endpoint)) != nil else { return false }
        let saved = ConnectionProfiles.load(defaults)
        return saved.selected == source && saved.connection(source).endpoint == endpoint
    }

    static func enabled(source: MonitorSource, endpoint: String, defaults: UserDefaults) -> Bool {
        defaults.data(forKey: key(source)) == binding(source, endpoint) && matchesSaved(source, endpoint, defaults)
    }

    @discardableResult
    static func set(_ enabled: Bool, source: MonitorSource, endpoint: String, defaults: UserDefaults) -> Bool {
        let preference = key(source), id = binding(source, endpoint)
        if enabled {
            guard matchesSaved(source, endpoint, defaults) else { return false }
            defaults.set(id, forKey: preference)
        } else if defaults.data(forKey: preference) == id {
            defaults.removeObject(forKey: preference)
        }
        return (defaults.data(forKey: preference) == id) == enabled
    }
}
#endif

enum Vault {
    static let service = "local.homeatlas.NikkiMonitor.controller"
    static func query(_ endpoint: String) -> [String: Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service, kSecAttrAccount as String:endpoint]
    }
    #if UNIFIED_DESK
    enum ReadFailure: Error { case denied }
    static let hostedService = "local.homeatlas.DesktopSuite.Nikki.controller"
    private static func lookup(_ request: [String: Any]) -> (OSStatus, Data?) {
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        return (status, value as? Data)
    }
    static func readForHost(_ endpoint: String, context: LAContext,
                            lookup: ([String: Any]) -> (OSStatus, Data?) = lookup) throws -> String {
        // Login-keychain items may prompt despite LAContext.interactionNotAllowed.
        // Without explicit opt-in, startup must never query legacy items, even for metadata.
        let interactive = !context.interactionNotAllowed
        // A denied or locked entry must not be treated as missing. Never copy
        // the old secret into the host keychain service or silently replace it.
        for target in interactive ? [hostedService, service] : [hostedService] {
            var q = query(endpoint)
            q[kSecAttrService as String] = target
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            q[kSecUseAuthenticationContext as String] = context
            q[kSecUseDataProtectionKeychain as String] = true
            var (result, value) = lookup(q)
            if interactive && (result == errSecItemNotFound || result == errSecMissingEntitlement) {
                q[kSecUseDataProtectionKeychain as String] = nil
                (result, value) = lookup(q)
            }
            if result == errSecItemNotFound { continue }
            if interactive && (result == errSecUserCanceled || result == errSecAuthFailed) {
                throw ReadFailure.denied
            }
            guard result == errSecSuccess, let bytes = value,
                  let text = String(data: bytes, encoding: .utf8), validSecret(text) else {
                throw APIError.message("未能读取 Nikki 密钥，请在设置中授权后重试")
            }
            return text
        }
        throw APIError.message("未找到可用密钥，请在设置中填写或重试授权")
    }
    static func validSecret(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            value.utf8.count <= 4096 && !value.contains("\n") && !value.contains("\r")
    }
    #else
    static func read(_ endpoint: String) -> String {
        var q = query(endpoint); q[kSecReturnData as String] = true
        var data: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &data) == errSecSuccess, let value = data as? Data else { return "" }
        return String(data: value, encoding: .utf8) ?? ""
    }
    #endif
    static func save(_ secret: String, endpoint: String) throws {
        guard !secret.contains("\n"), !secret.contains("\r"), secret.utf8.count <= 4096 else { throw APIError.message("密钥格式不正确") }
        var q = query(endpoint)
        #if UNIFIED_DESK
        guard validSecret(secret) else { throw APIError.message("请输入有效密钥，不能用空值替换") }
        q[kSecAttrService as String] = hostedService
        #endif
        let value = [kSecValueData as String: Data(secret.utf8)]
        func store(_ key: [String: Any]) -> OSStatus {
            let status = SecItemUpdate(key as CFDictionary, value as CFDictionary)
            guard status == errSecItemNotFound else { return status }
            var item = key
            item.merge(value) { _, new in new }
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            return SecItemAdd(item as CFDictionary, nil)
        }
        #if UNIFIED_DESK
        var protected = q
        protected[kSecUseDataProtectionKeychain as String] = true
        var status = store(protected)
        if status == errSecMissingEntitlement { status = store(q) }
        #else
        let status = store(q)
        #endif
        guard status == errSecSuccess else { throw APIError.message("钥匙串保存失败（\(status)）") }
    }
}

enum APIError: LocalizedError {
    case status(Int), message(String)
    var errorDescription: String? { switch self {
    case .status(401): return "控制密钥不正确，请检查连接设置"
    case .status(let code): return "接口返回 \(code)"
    case .message(let text): return text
    } }
}
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
final class NikkiAPI {
    let settings: ConnectionSettings
    private let secret: String
    let session: URLSession
    init(settings: ConnectionSettings, secret: String) {
        self.settings = settings; self.secret = secret
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = ["HTTPEnable":0, "HTTPSEnable":0, "SOCKSEnable":0]
        config.timeoutIntervalForRequest = 12; config.timeoutIntervalForResource = 15
        config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }
    func close() { session.invalidateAndCancel() }
    func request(_ path: [String], query: [URLQueryItem] = [], method: String = "GET", body: Data? = nil, websocket: Bool = false) throws -> URLRequest {
        #if UNIFIED_DESK
        guard Vault.validSecret(secret) else { throw APIError.message("未获得 Nikki 密钥，已暂停连接") }
        #endif
        let base = try ConnectionSettings.normalized(settings.endpoint)
        var c = URLComponents(string: base)!
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        c.percentEncodedPath = "/" + path.map { $0.addingPercentEncoding(withAllowedCharacters: allowed)! }.joined(separator: "/")
        c.queryItems = query.isEmpty ? nil : query
        if websocket { c.scheme = c.scheme == "https" ? "wss" : "ws" }
        guard !secret.contains("\r"), !secret.contains("\n") else { throw APIError.message("密钥格式不正确") }
        var r = URLRequest(url: c.url!); r.httpMethod = method; r.httpBody = body
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !secret.isEmpty { r.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization") }
        return r
    }
    func responseData(_ path: [String], query: [URLQueryItem] = [], method: String = "GET", body: Data? = nil) async throws -> Data {
        let (data, response) = try await session.data(for: request(path, query: query, method: method, body: body))
        guard let code = (response as? HTTPURLResponse)?.statusCode else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(code) else { throw APIError.status(code) }
        guard data.count < 16_000_000 else { throw URLError(.cannotParseResponse) }
        return data
    }
    func json(_ path: [String], query: [URLQueryItem] = [], method: String = "GET", body: Data? = nil) async throws -> [String: Any] {
        let data = try await responseData(path, query: query, method: method, body: body)
        if data.isEmpty { return [:] }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw URLError(.cannotParseResponse) }
        return json
    }
    func measure(_ target: NikkiDelayTarget) async throws -> Int {
        let result = try await json(target.path, query: [
            URLQueryItem(name: "url", value: "https://www.gstatic.com/generate_204"),
            URLQueryItem(name: "timeout", value: "8000"),
        ])
        guard let delay = NikkiData.number(result["delay"]),
              delay > 0, delay < 60_000, delay.rounded() == delay else {
            throw URLError(.cannotParseResponse)
        }
        return Int(delay)
    }

    func select(group: String, node: String) async throws {
        // Re-read the exact group immediately before the only mutating request.
        let current = try await json(["proxies", group])
        guard current["type"] as? String == "Selector", (current["all"] as? [String])?.contains(node) == true else {
            throw APIError.message("节点列表已变化，请刷新后重选")
        }
        if current["now"] as? String == node { return }
        _ = try await json(["proxies", group], method: "PUT", body: JSONSerialization.data(withJSONObject: ["name":node]))
        let confirmed = try await json(["proxies", group])
        guard confirmed["now"] as? String == node else { throw APIError.message("切换结果未确认，请刷新查看当前节点") }
    }
}

struct NikkiDelayTarget: Hashable {
    let node: String
    let provider: String?

    var path: [String] {
        if let provider { return ["providers", "proxies", provider, node, "healthcheck"] }
        return ["proxies", node, "delay"]
    }

    static func resolve(_ name: String, proxies: [String: [String: Any]],
                        providers: [String: [String: Any]], topLevel: Set<String>) -> Self? {
        guard let leaf = NikkiData.leaf(name, proxies: proxies),
              !["DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE"].contains(leaf.uppercased()),
              !["direct", "reject", "rejectdrop", "pass", "compatible"].contains(
                (proxies[leaf]?["type"] as? String ?? "").lowercased()
              ) else { return nil }
        if topLevel.contains(leaf) { return Self(node: leaf, provider: nil) }
        let matches = providers.keys.filter { provider in
            (providers[provider]?["proxies"] as? [[String: Any]])?.contains {
                $0["name"] as? String == leaf
            } == true
        }
        guard matches.count == 1 else { return nil }
        return Self(node: leaf, provider: matches[0])
    }
}

enum NikkiData {
    static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue.isFinite, n.doubleValue >= 0 else { return nil }
        return n.doubleValue
    }
    static func leaf(_ name: String, proxies: [String: [String: Any]]) -> String? {
        var seen = Set<String>(), current = name
        for _ in 0..<32 {
            guard seen.insert(current).inserted, let node = proxies[current] else { return nil }
            guard let next = node["now"] as? String, !next.isEmpty else {
                return node["all"] == nil ? current : nil
            }
            current = next
        }
        return nil
    }
    static func includingProviderNodes(_ proxies:[String:[String:Any]],providers:[String:[String:Any]])->[String:[String:Any]] {
        var result=proxies
        for provider in providers.keys.sorted() {
            for node in providers[provider]?["proxies"] as? [[String:Any]] ?? [] {
                if let name=node["name"] as? String,result[name]==nil { result[name]=node }
            }
        }
        return result
    }
    /// Follow the selected group's terminal node; never guess between duplicate names.
    static func matchingProvider(group: String, selected: String, proxies: [String:[String:Any]], providers: [String:[String:Any]]) -> String? {
        if !selected.isEmpty { return providers[selected] != nil ? selected : nil }
        guard let node = leaf(group, proxies: proxies), !["DIRECT", "REJECT", "REJECT-DROP", "PASS"].contains(node) else { return nil }
        let matches = providers.keys.filter { key in
            guard providers[key]?["subscriptionInfo"] is [String:Any],
                  let members = providers[key]?["proxies"] as? [[String:Any]] else { return false }
            return members.contains { $0["name"] as? String == node }
        }
        return matches.count == 1 ? matches.first : nil
    }
    static func recentDelay(_ node: [String: Any]?, now: Date = Date()) -> Int? {
        guard let history = node?["history"] as? [[String: Any]], let last = history.last,
              let value = number(last["delay"]), value > 0, value < 60000,
              let stamp = last["time"] as? String else { return nil }
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = f.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp), (0...600).contains(now.timeIntervalSince(date)) else { return nil }
        return Int(value)
    }
    static func subscription(_ provider: [String: Any]?, snapshot: inout MonitorSnapshot) {
        snapshot.usedBytes = nil; snapshot.totalBytes = nil; snapshot.expiresAt = nil; snapshot.subscriptionUpdatedAt = nil
        guard let info = provider?["subscriptionInfo"] as? [String: Any] else { return }
        if let up = number(info["Upload"] ?? info["upload"]), let down = number(info["Download"] ?? info["download"]), (up+down).isFinite { snapshot.usedBytes = up+down }
        if let total = number(info["Total"] ?? info["total"]), total > 0 { snapshot.totalBytes = total }
        if let expire = number(info["Expire"] ?? info["expire"]), expire > 0 { snapshot.expiresAt = Date(timeIntervalSince1970: expire) }
        if let stamp = provider?["updatedAt"] as? String {
            let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
            snapshot.subscriptionUpdatedAt = f.date(from: stamp) ?? ISO8601DateFormatter().date(from: stamp)
        }
    }
}
