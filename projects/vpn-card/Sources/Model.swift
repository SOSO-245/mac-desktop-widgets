import Foundation
import SQLite3

enum ProxyClient: String, CaseIterable {
    case flclash, shadowrocket
    var title: String { self == .flclash ? "FlClash" : "Shadowrocket" }
    var appPath: String { "/Applications/\(title).app" }
    var other: ProxyClient { self == .flclash ? .shadowrocket : .flclash }
}

enum ProxyNodeLabels {
    static func isInformation(_ name: String) -> Bool {
        // Providers may encode quota/expiry notices as proxy entries. Share the
        // same conservative label check across both clients and node pickers.
        let compact = name.folding(options: [.widthInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "[\\s\\u200B-\\u200D\\uFEFF]", with: "", options: .regularExpression)
        let labels = ["剩余流量", "套餐到期", "到期时间", "剩余时间", "流量重置", "订阅到期", "下次重置",
                      "重置倒计时", "套餐已到期", "套餐已过期", "订阅已过期"]
        if labels.contains(where: compact.contains) { return true }
        let patterns = [
            #"(?:距离|距)重置(?:剩余|还有|还剩|剩|:|：)*\d+(?:\.\d+)?(?:天|日|小时|分钟)"#,
            #"\d+(?:\.\d+)?[kmgt]i?b?[|/｜]\d+(?:\.\d+)?[kmgt]i?b?(?![a-z])"#,
            #"(?:remainingtraffic|trafficremaining|remainingdata|expires?(?:at|on)?|reset(?:in|after)|daysleft)[:：]?\d"#
        ]
        return patterns.contains { compact.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }
}

enum TrafficScope: String, CaseIterable {
    case all, proxyOnly
    var title: String { self == .all ? "代理＋直连" : "仅代理" }
    static func load() -> TrafficScope {
        TrafficScope(rawValue: UserDefaults.standard.string(forKey: "flclashTrafficScope") ?? "") ?? .all
    }
}

struct MonitorSnapshot {
    var client: ProxyClient = .flclash
    var profileName: String?
    var usedBytes: Double?
    var totalBytes: Double?
    var expiresAt: Date?
    var subscriptionUpdatedAt: Date?
    var nodeName: String?
    var metadataIssue: String?
    var groupName: String?
    var latencyMS: Int?
    var latencyIsLive = false
    var latencyKind = "最近测速"
    var trafficScope: TrafficScope = .all
    var trafficLabel: String { client == .shadowrocket ? "隧道总流量" : trafficScope.title }
    var trafficHint: String {
        #if UNIFIED_DESK
        if trafficScope == .proxyOnly && client == .flclash {
            return "按相邻采样的活动连接估算代理速率，排除直连和拒绝连接。短连接可能漏计，不能用于核对套餐账单。"
        }
        #endif
        if client == .shadowrocket { return "Shadowrocket 仅提供隧道总速率，暂不能拆分代理与直连。" }
        return trafficScope == .all
            ? "FlClash 核心处理的代理与直连流量；不含绕过核心的整机流量。"
            : "按每秒活动连接采样，排除直连与拒绝连接；短连接可能漏计，为近似速率，不是套餐计费用量。"
    }
    var uploadBps: Double?
    var downloadBps: Double?
    var connectionCount: Int?
    var connectionState = "正在连接 FlClash"
    var isConnected = false
    var isRunning = false
    var sampledAt: Date?
    var trafficComparison: [TrafficPairPoint]? = nil
    var speedHistory: [Double] = []
    var uploadSpeedHistory: [Double] = []
}

enum SubscriptionCountdown {
    static func text(expiry: Date?, now: Date = Date()) -> String {
        guard let expiry else { return "到期时间未知" }
        let seconds = expiry.timeIntervalSince(now)
        guard seconds.isFinite else { return "到期时间未知" }
        guard seconds > 0 else { return "套餐已到期" }
        if seconds >= 86400 { return "距到期 \(Int(seconds / 86400)) 天" }
        if seconds >= 3600 { return "距到期 \(Int(seconds / 3600)) 小时" }
        return "距到期 \(max(1,Int(ceil(seconds / 60)))) 分钟"
    }
}

struct ActiveSubscription {
    let id: String
    let name: String
    let usedBytes: Double?
    let totalBytes: Double?
    let expiresAt: Date?
    let updatedAt: Date?
    let currentGroup: String?
    let selected: [String: String]

    static func decode(configuration: [String: Any]) -> ActiveSubscription? {
        // Never fall back to the first profile; it may be inactive or deleted.
        guard let id = identifier(configuration["currentProfileId"]),
              let profiles = configuration["profiles"] as? [[String: Any]],
              let profile = profiles.first(where: { identifier($0["id"]) == id }) else { return nil }
        let info = profile["subscriptionInfo"] as? [String: Any] ?? [:]
        let upload = nonnegative(info["upload"])
        let download = nonnegative(info["download"])
        let used = upload.flatMap { up in download.flatMap { down -> Double? in
            let sum = up + down
            return sum.isFinite ? sum : nil
        } }
        let total = nonnegative(info["total"]).flatMap { $0 > 0 ? $0 : nil }
        let expiry = nonnegative(info["expire"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        let rawDate = profile["lastUpdateDate"] as? String
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var updated = rawDate.flatMap { formatter.date(from: $0) ?? ISO8601DateFormatter().date(from: $0) }
        if updated == nil, let rawDate {
            let local = DateFormatter()
            local.locale = Locale(identifier: "en_US_POSIX")
            local.timeZone = .current
            local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSS"
            updated = local.date(from: rawDate)
        }
        if let timestamp = profile["updatedAtUnix"] as? Double, timestamp.isFinite, timestamp > 0 {
            updated = Date(timeIntervalSince1970: timestamp)
        }
        return ActiveSubscription(id: id, name: (profile["label"] as? String) ?? "当前套餐",
                                  usedBytes: used, totalBytes: total, expiresAt: expiry,
                                  updatedAt: updated, currentGroup: profile["currentGroupName"] as? String,
                                  selected: profile["selectedMap"] as? [String: String] ?? [:])
    }

    private static func identifier(_ value: Any?) -> String? {
        if let value = value as? String { return value }
        if let value = value as? NSNumber { return value.stringValue }
        return nil
    }
    private static func nonnegative(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue >= 0 else { return nil }
        return number.doubleValue
    }
}

enum FlClashPreferences {
    static func read() throws -> [String: Any] {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/com.follow.clash.plist")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), options: [], format: nil)
        guard let values = plist as? [String: Any], let text = values["flutter.config"] as? String,
              let bytes = text.data(using: .utf8),
              let config = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let database = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.follow.clash/database.sqlite")
        return try addingDatabaseProfile(to: config, database: database)
    }

    static func addingDatabaseProfile(to configuration: [String: Any], database: URL) throws -> [String: Any] {
        // Old versions embed profiles. New versions keep only the selected ID here.
        if configuration["profiles"] != nil { return configuration }
        var config = configuration
        config["profiles"] = [[String: Any]]()
        guard let rawID = configuration["currentProfileId"],
              let id = Int64(String(describing: rawID)) else { return config }
        var db: OpaquePointer?
        guard sqlite3_open_v2(database.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            if let db { sqlite3_close(db) }
            throw CocoaError(.fileReadUnknown)
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 100)
        var statement: OpaquePointer?
        // Never select subscription URLs, passwords or node secrets.
        let sql = "SELECT id,label,current_group_name,last_update_date,subscription_info,selected_map FROM profiles WHERE id=? LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, id)
        let result = sqlite3_step(statement)
        if result == SQLITE_DONE { return config }
        guard result == SQLITE_ROW else { throw CocoaError(.fileReadUnknown) }
        func text(_ column: Int32) -> String? {
            guard sqlite3_column_type(statement, column) != SQLITE_NULL,
                  sqlite3_column_bytes(statement, column) <= 1_048_576,
                  let value = sqlite3_column_text(statement, column) else { return nil }
            return String(cString: value)
        }
        func object(_ column: Int32) -> Any? {
            guard let bytes = text(column)?.data(using: .utf8) else { return nil }
            return try? JSONSerialization.jsonObject(with: bytes)
        }
        var profile: [String: Any] = ["id": String(sqlite3_column_int64(statement, 0)),
                                     "label": text(1) ?? "当前套餐"]
        profile["currentGroupName"] = text(2)
        if sqlite3_column_type(statement, 3) != SQLITE_NULL {
            profile["updatedAtUnix"] = Double(sqlite3_column_int64(statement, 3))
        }
        profile["subscriptionInfo"] = object(4)
        profile["selectedMap"] = object(5)
        config["profiles"] = [profile]
        return config
    }
}

enum FlClashAuthorization {
    static func apply(to request: URLRequest, secret: String) throws -> URLRequest {
        #if UNIFIED_DESK
        guard !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw URLError(.userAuthenticationRequired)
        }
        #endif
        guard let url = request.url, ["http", "ws"].contains(url.scheme ?? ""),
              url.host == "127.0.0.1", url.port == 9090,
              url.user == nil, url.password == nil,
              secret.utf8.count <= 4096, !secret.contains("\r"), !secret.contains("\n") else {
            throw URLError(.badURL)
        }
        var request = request
        if !secret.isEmpty { request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization") }
        return request
    }
}

enum ConnectionMetrics {
    static func count(_ payload:[String:Any]?) -> Int? {
        (payload?["connections"] as? [[String:Any]])?.count
    }
}

/// Both modes are sampled at the same instant; nil is unknown, never zero.
struct TrafficPairPoint: Codable {
    let allDown: Double?
    let allUp: Double?
    let proxyDown: Double?
    let proxyUp: Double?
    func value(proxy: Bool, upload: Bool) -> Double? {
        proxy ? (upload ? proxyUp : proxyDown) : (upload ? allUp : allDown)
    }
}
extension MonitorSnapshot {
    mutating func selectTrafficComparison() {
        guard let p=trafficComparison?.last else {uploadBps=nil;downloadBps=nil;return}
        let proxy=trafficScope == .proxyOnly
        uploadBps=p.value(proxy:proxy,upload:true);downloadBps=p.value(proxy:proxy,upload:false)
        speedHistory=(trafficComparison ?? []).compactMap{$0.value(proxy:proxy,upload:false)}
        uploadSpeedHistory=(trafficComparison ?? []).compactMap{$0.value(proxy:proxy,upload:true)}
    }
    mutating func recordTrafficComparison(_ p:TrafficPairPoint) {
        trafficComparison=Array(((trafficComparison ?? [])+[p]).suffix(30))
        selectTrafficComparison()
    }
}
