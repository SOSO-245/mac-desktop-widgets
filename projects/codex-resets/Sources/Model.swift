import Foundation

let resetsWebsite = URL(string: "https://codex-resets.com/zh-CN")!
let antigravityWebsite = URL(string: "https://antigravity-reset.org/zh-CN")!
let resetsWidgetKind = "CodexResetsWidget"

enum ResetPlatform: String, CaseIterable, Codable {
    case codex
    case antigravity

    static let storageKey = "reset.selectedPlatform.v1"

    static func current(in defaults: UserDefaults = .standard) -> ResetPlatform {
        guard let raw = defaults.string(forKey: storageKey),
              let value = ResetPlatform(rawValue: raw) else { return .codex }
        return value
    }

    func save(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.storageKey)
    }

    var title: String { self == .codex ? "Codex 重置" : "反重力重置" }
    var shortTitle: String { self == .codex ? "Codex" : "反重力" }
    var menuPrefix: String { self == .codex ? "Codex" : "反重力" }
    var website: URL { self == .codex ? resetsWebsite : antigravityWebsite }
    var widgetRouteURL: URL { URL(string: "codexresets://website?platform=\(rawValue)")! }
    var sourceCredit: String { self == .codex ? "Codex Resets ↗" : "Antigravity Reset ↗" }
    var other: ResetPlatform { self == .codex ? .antigravity : .codex }
}

enum ResetNavigation {
    static let widgetURL = URL(string: "codexresets://website")!

    static func originalPostURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw), url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(), ["x.com", "www.x.com", "twitter.com", "www.twitter.com"].contains(host),
              url.user == nil, url.password == nil, url.port == nil,
              url.path.range(of: "^/[A-Za-z0-9_]+/status/[0-9]+/?$", options: .regularExpression) != nil else { return nil }
        return url
    }

    static func websiteDestination(for url: URL) -> URL? {
        // Accept the explicit platform routes and legacy cached URLs only.
        // Never forward an arbitrary URL or URL-supplied redirect destination.
        if url == widgetURL || url == resetsWebsite || url == ResetPlatform.codex.widgetRouteURL {
            return resetsWebsite
        }
        if url == antigravityWebsite || url == ResetPlatform.antigravity.widgetRouteURL {
            return antigravityWebsite
        }
        return nil
    }
}

struct APIEnvelope<T: Codable>: Codable {
    let data: T
    let meta: APIMeta
}
struct APIMeta: Codable { let apiVersion: String; let generatedAt: Date }
struct ResetSource: Codable { let type: String; let author: String?; let url: String? }
struct ResetEvent: Codable, Identifiable {
    let id: String
    let resetType: String
    let announcedAt: Date
    let source: ResetSource
    var typeLabel: String {
        switch resetType {
        case "regular": return "常规额度"
        case "banked": return "储备额度"
        case "ag_gemini": return "Gemini 配额"
        case "ag_multi": return "多模型重置"
        case "ag_all": return "全模型重置"
        default: return "额度重置"
        }
    }
}
struct ScheduledReset: Codable {
    let id: String
    let status: String
    let resetType: String
    let announcedAt: Date
    let scheduledFor: Date?
}
struct ActiveWatch: Codable, Equatable {
    var level: String? = nil
    var resetChancePercent: Int? = nil
    var forecastWindow: String? = nil
    var observedAt: Date? = nil
    var expiresAt: Date? = nil

    init(level: String? = nil, resetChancePercent: Int? = nil, forecastWindow: String? = nil, observedAt: Date? = nil, expiresAt: Date? = nil) {
        self.level = level
        self.resetChancePercent = resetChancePercent
        self.forecastWindow = forecastWindow
        self.observedAt = observedAt
        self.expiresAt = expiresAt
    }
}
struct ResetStats: Codable {
    let total: Int
    let lastResetAt: Date?
    let daysSinceLast: Double?
    let avgIntervalDays: Double?
}
struct ResetStatus: Codable {
    let latestReset: ResetEvent?
    let scheduledReset: ScheduledReset?
    let activeWatch: ActiveWatch?
    let stats: ResetStats
}

enum ForecastTier: String, Codable, Equatable {
    case cooling
    case inWindow
    case overdue
}

struct ResetForecast: Equatable {
    let tier: ForecastTier
    let medianDays: Double
    let recentMeanDays: Double
    let elapsedDays: Double
    let ratio: Double
    let nextPeakStart: Date
    let nextPeakEnd: Date

    var isActionable: Bool { tier == .inWindow || tier == .overdue }
}

enum ResetPhase: Equatable {
    case scheduled(Date), awaitingConfirmation, unscheduledTime, watching, noSchedule, unavailable
}

struct ResetSnapshot {
    var status: ResetStatus?
    var history: [ResetEvent]
    var checkedAt: Date?
    var generatedAt: Date?
    var issue: String?
    var isSample = false
    var platform: ResetPlatform = .codex
    var forecast: ResetForecast? = nil

    static let empty = ResetSnapshot(status: nil, history: [], checkedAt: nil, generatedAt: nil, issue: nil)
    static func empty(for platform: ResetPlatform) -> ResetSnapshot {
        ResetSnapshot(status: nil, history: [], checkedAt: nil, generatedAt: nil, issue: nil, isSample: false, platform: platform, forecast: nil)
    }

    func phase(at now: Date) -> ResetPhase {
        guard let status else { return .unavailable }
        if let scheduled = status.scheduledReset, scheduled.status == "scheduled" {
            guard let deadline = scheduled.scheduledFor else { return .unscheduledTime }
            return deadline > now ? .scheduled(deadline) : .awaitingConfirmation
        }
        if let watch = status.activeWatch, let expiresAt = watch.expiresAt, expiresAt > now { return .watching }
        if let forecast, forecast.isActionable { return .watching }
        return .noSchedule
    }

    func isStale(at now: Date) -> Bool {
        guard let checkedAt, let generatedAt else { return true }
        return issue != nil || now.timeIntervalSince(checkedAt) > 3600 || now.timeIntervalSince(generatedAt) > 21600
    }

    func freshness(at now: Date) -> String {
        if isSample { return "示例" }
        guard status != nil else { return issue == nil ? "待更新" : "连接失败" }
        return isStale(at: now) ? "缓存" : "已更新"
    }

    static var sample: ResetSnapshot { sample(for: .codex) }

    static func sample(for platform: ResetPlatform) -> ResetSnapshot {
        let now = Date()
        if platform == .codex {
            let source = ResetSource(type: "x_post", author: "thsottiaux", url: nil)
            let events = [2.4, 4.8, 7.4].enumerated().map {
                ResetEvent(id: "sample-\($0.offset)", resetType: "regular", announcedAt: now.addingTimeInterval(-$0.element * 86400), source: source)
            }
            return ResetSnapshot(
                status: ResetStatus(
                    latestReset: events[0],
                    scheduledReset: ScheduledReset(id: "sample", status: "scheduled", resetType: "regular", announcedAt: now.addingTimeInterval(-3600), scheduledFor: now.addingTimeInterval(3900)),
                    activeWatch: nil,
                    stats: ResetStats(total: 64, lastResetAt: events[0].announcedAt, daysSinceLast: 2.4, avgIntervalDays: 6.3)
                ),
                history: events,
                checkedAt: now,
                generatedAt: now,
                issue: nil,
                isSample: true,
                platform: .codex,
                forecast: nil
            )
        } else {
            let source = ResetSource(type: "x_post", author: "_mohansolo", url: "https://x.com/_mohansolo/status/2129336314948681895")
            let offsets = [4.6, 8.6, 13.3, 16.7, 19.2, 21.7]
            let types = ["ag_gemini", "ag_gemini", "ag_multi", "ag_gemini", "ag_all", "ag_gemini"]
            let events = offsets.enumerated().map { index, days in
                ResetEvent(id: "ag-sample-\(index)", resetType: types[index], announcedAt: now.addingTimeInterval(-days * 86400), source: source)
            }
            let fc = AntigravityForecastEngine.compute(events: events, now: now)
            return ResetSnapshot(
                status: ResetStatus(
                    latestReset: events[0],
                    scheduledReset: nil,
                    activeWatch: nil,
                    stats: ResetStats(total: 16, lastResetAt: events[0].announcedAt, daysSinceLast: 4.6, avgIntervalDays: fc?.recentMeanDays ?? 4.1)
                ),
                history: Array(events.prefix(3)),
                checkedAt: now,
                generatedAt: now,
                issue: nil,
                isSample: true,
                platform: .antigravity,
                forecast: fc
            )
        }
    }
}

enum ResetJSON {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            if let value = parseISO8601(text) { return value }
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Invalid ISO 8601 date"))
        }
        return decoder
    }

    static func parseISO8601(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = fractional.date(from: text) { return value }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}

enum AntigravityForecastEngine {
    static func quantile(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        if sorted.count == 1 { return sorted[0] }
        let pos = Double(sorted.count - 1) * min(1, max(0, q))
        let base = Int(floor(pos))
        let rest = pos - Double(base)
        if base + 1 < sorted.count {
            return sorted[base] + rest * (sorted[base + 1] - sorted[base])
        }
        return sorted[base]
    }

    static func nextPeakWindow(now: Date) -> (Date, Date) {
        var cal = Calendar(identifier: .gregorian)
        let ptZone = TimeZone(identifier: "America/Los_Angeles") ?? TimeZone(secondsFromGMT: -28800)!
        cal.timeZone = ptZone
        let baseDay = cal.startOfDay(for: now)
        for offset in 0..<10 {
            guard let day = cal.date(byAdding: .day, value: offset, to: baseDay) else { continue }
            if cal.component(.weekday, from: day) == 1 { continue } // Sunday has 0 historical drops
            var startComps = cal.dateComponents([.year, .month, .day], from: day)
            startComps.hour = 10; startComps.minute = 0; startComps.second = 0
            var endComps = startComps
            endComps.hour = 16
            if let start = cal.date(from: startComps), let end = cal.date(from: endComps), end > now {
                return (start, end)
            }
        }
        let fallback = now.addingTimeInterval(3600)
        return (fallback, fallback.addingTimeInterval(6 * 3600))
    }

    static func compute(events: [ResetEvent], now: Date) -> ResetForecast? {
        let sorted = events.sorted { $0.announcedAt > $1.announcedAt }
        guard sorted.count >= 2 else { return nil }
        let latest = sorted[0].announcedAt
        let cutoff = latest.addingTimeInterval(-45 * 86400)
        let recent = sorted.filter { $0.announcedAt >= cutoff }
        let sample = recent.count >= 4 ? recent : Array(sorted.prefix(min(6, sorted.count)))
        let gaps = zip(sample, sample.dropFirst()).map {
            $0.0.announcedAt.timeIntervalSince($0.1.announcedAt) / 86400
        }.filter { $0 > 0 }
        guard !gaps.isEmpty else { return nil }
        let sortedGaps = gaps.sorted()
        let median = quantile(sortedGaps, 0.5)
        let mean = gaps.reduce(0, +) / Double(gaps.count)
        let elapsed = max(0, now.timeIntervalSince(latest) / 86400)
        let ratio = median > 0 ? elapsed / median : 0
        let tier: ForecastTier = ratio > 1.15 ? .overdue : (ratio >= 0.70 ? .inWindow : .cooling)
        let (peakStart, peakEnd) = nextPeakWindow(now: now)
        return ResetForecast(
            tier: tier,
            medianDays: median,
            recentMeanDays: mean,
            elapsedDays: elapsed,
            ratio: ratio,
            nextPeakStart: peakStart,
            nextPeakEnd: peakEnd
        )
    }
}

private struct CachedResponse: Codable { let data: Data; let etag: String?; let checkedAt: Date }
private struct AntigravityCachedRecord: Codable {
    let events: [ResetEvent]
    let generatedAt: Date
    let checkedAt: Date
    let etag: String?
    let lastModified: String?
    let backupEtag: String?
}

enum ResetFetchError: Error { case response, http(Int), missingCache, invalidPayload }

enum AntigravityHTMLParser {
    private struct RawItem: Decodable {
        let id: String
        let isoUtc: String
        let scope: String?
        let sourceUrl: String?
    }

    static func mapScope(_ raw: String?) -> String {
        switch raw?.lowercased() {
        case "all": return "ag_all"
        case "multi": return "ag_multi"
        default: return "ag_gemini"
        }
    }

    static func parse(html: String) throws -> [ResetEvent] {
        guard let idRange = html.range(of: "id=\"agr-resets-json\"") ?? html.range(of: "id='agr-resets-json'"),
              let openEnd = html[idRange.upperBound...].range(of: ">"),
              let closeStart = html[openEnd.upperBound...].range(of: "</script>", options: .caseInsensitive) else {
            throw ResetFetchError.invalidPayload
        }
        let jsonText = String(html[openEnd.upperBound..<closeStart.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = jsonText.data(using: .utf8) else { throw ResetFetchError.invalidPayload }
        let items = try ResetJSON.decoder().decode([RawItem].self, from: data)
        var events: [ResetEvent] = []
        var seenIDs = Set<String>()
        for item in items {
            guard !item.id.isEmpty, seenIDs.insert(item.id).inserted,
                  let announcedAt = ResetJSON.parseISO8601(item.isoUtc) else { continue }
            events.append(ResetEvent(
                id: item.id,
                resetType: mapScope(item.scope),
                announcedAt: announcedAt,
                source: ResetSource(type: "x_post", author: "_mohansolo", url: item.sourceUrl)
            ))
        }
        guard !events.isEmpty else { throw ResetFetchError.invalidPayload }
        return events.sorted { $0.announcedAt > $1.announcedAt }
    }
}

enum AntigravityBackupParser {
    private struct Envelope: Decodable {
        let meta: Meta
        let data: [Item]
    }
    private struct Meta: Decodable {
        let apiVersion: String
        let generatedAt: Date
    }
    private struct Item: Decodable {
        let id: String
        let kind: String
        let scope: String?
        let product: String?
        let announcedAt: Date
        let source: ResetSource
    }

    static func parse(data: Data) throws -> (events: [ResetEvent], generatedAt: Date) {
        let decoded = try ResetJSON.decoder().decode(Envelope.self, from: data)
        guard decoded.meta.apiVersion == "v1" else { throw ResetFetchError.invalidPayload }
        var events: [ResetEvent] = []
        var seenIDs = Set<String>()
        for item in decoded.data {
            guard item.kind == "reset",
                  item.product == nil || item.product == "antigravity",
                  !item.id.isEmpty, seenIDs.insert(item.id).inserted else { continue }
            events.append(ResetEvent(
                id: item.id,
                resetType: AntigravityHTMLParser.mapScope(item.scope),
                announcedAt: item.announcedAt,
                source: item.source
            ))
        }
        guard !events.isEmpty else { throw ResetFetchError.invalidPayload }
        return (events.sorted { $0.announcedAt > $1.announcedAt }, decoded.meta.generatedAt)
    }
}

enum ResetClient {
    private static let store = ResetStore()
    private static let antigravityStore = AntigravityResetStore()

    static func load(force: Bool = false) async -> ResetSnapshot {
        await store.load(force: force)
    }

    static func load(platform: ResetPlatform, force: Bool = false) async -> ResetSnapshot {
        switch platform {
        case .codex: return await store.load(force: force)
        case .antigravity: return await antigravityStore.load(force: force)
        }
    }
}

actor ResetStore {
    private let session: URLSession
    private let defaults: UserDefaults
    private func retryDate(_ path: String) -> Date? { defaults.object(forKey: "public-api-retry-" + path) as? Date }
    private var inFlight: Task<ResetSnapshot, Never>?
    init(session: URLSession? = nil, defaults: UserDefaults = .standard) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 25
        self.session = session ?? URLSession(configuration: config); self.defaults = defaults
    }
    func load(force: Bool = false) async -> ResetSnapshot {
        if let inFlight { return await inFlight.value }
        let task = Task { await self.fetchSnapshot(force: force) }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }
    private func fetchSnapshot(force: Bool) async -> ResetSnapshot {
        var result = ResetSnapshot.empty(for: .codex)
        do {
            let status: (APIEnvelope<ResetStatus>, Date) = try await fetch("status", force: force)
            result.status = status.0.data; result.generatedAt = status.0.meta.generatedAt; result.checkedAt = status.1
        } catch {
            if let cache = cached("status"), let status = try? ResetJSON.decoder().decode(APIEnvelope<ResetStatus>.self, from: cache.data) {
                result.status = status.data; result.generatedAt = status.meta.generatedAt; result.checkedAt = cache.checkedAt
            }
            result.issue = "网络暂不可用，保留上次数据"
        }
        do {
            let history: (APIEnvelope<[ResetEvent]>, Date) = try await fetch("resets?limit=3&order=desc", force: force)
            result.history = history.0.data.sorted { $0.announcedAt > $1.announcedAt }
        } catch {
            if let cache = cached("resets?limit=3&order=desc"), let history = try? ResetJSON.decoder().decode(APIEnvelope<[ResetEvent]>.self, from: cache.data) {
                result.history = history.data.sorted { $0.announcedAt > $1.announcedAt }
            }
            result.issue = result.issue ?? "历史记录暂未更新"
        }
        return result
    }
    private func cached(_ path: String) -> CachedResponse? {
        guard let bytes = defaults.data(forKey: "public-api-v1-" + path) else { return nil }
        guard let cache = try? JSONDecoder().decode(CachedResponse.self, from: bytes) else {
            defaults.removeObject(forKey: "public-api-v1-" + path)
            return nil
        }
        return cache
    }
    private func fetch<T: Codable>(_ path: String, force: Bool) async throws -> (APIEnvelope<T>, Date) {
        var cache = cached(path)
        let now = Date()
        if let retry = retryDate(path), retry > now { throw ResetFetchError.http(429) }
        defaults.removeObject(forKey: "public-api-retry-" + path)
        if let saved = cache {
            let decoded = try? ResetJSON.decoder().decode(APIEnvelope<T>.self, from: saved.data)
            if decoded?.meta.apiVersion != "v1" {
                // Only discard unusable cache. Valid offline snapshots are retained.
                defaults.removeObject(forKey: "public-api-v1-" + path)
                cache = nil
            }
        }
        if !force, let cache, now.timeIntervalSince(cache.checkedAt) < 60 {
            return (try ResetJSON.decoder().decode(APIEnvelope<T>.self, from: cache.data), cache.checkedAt)
        }
        var request = URLRequest(url: URL(string: "https://codex-resets.com/api/v1/" + path)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("CodexResetsMacWidget/1.0", forHTTPHeaderField: "User-Agent")
        if let etag = cache?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ResetFetchError.response }
        if http.statusCode == 429 {
            let value = http.value(forHTTPHeaderField: "Retry-After") ?? "60"
            let formatter = DateFormatter(); formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(secondsFromGMT: 0); formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            let retry = Double(value).map { now.addingTimeInterval(max(1, $0)) } ?? formatter.date(from: value) ?? now.addingTimeInterval(60)
            defaults.set(retry, forKey: "public-api-retry-" + path)
            throw ResetFetchError.http(429)
        }
        let data: Data
        switch http.statusCode {
        case 200: data = bytes
        case 304:
            guard let cache else { throw ResetFetchError.missingCache }
            data = cache.data
        default: throw ResetFetchError.http(http.statusCode)
        }
        let decoded = try ResetJSON.decoder().decode(APIEnvelope<T>.self, from: data)
        guard decoded.meta.apiVersion == "v1" else { throw ResetFetchError.invalidPayload }
        let saved = CachedResponse(data: data, etag: http.value(forHTTPHeaderField: "ETag") ?? (http.statusCode == 304 ? cache?.etag : nil), checkedAt: now)
        defaults.set(try JSONEncoder().encode(saved), forKey: "public-api-v1-" + path)
        defaults.removeObject(forKey: "public-api-retry-" + path)
        return (decoded, now)
    }
}

actor AntigravityResetStore {
    private let session: URLSession
    private let defaults: UserDefaults
    private var inFlight: Task<ResetSnapshot, Never>?

    private static let cacheKey = "antigravity-v1-events"
    private static let primaryRetryKey = "antigravity-retry-primary"
    private static let backupRetryKey = "antigravity-retry-backup"
    private static let primaryURL = URL(string: "https://antigravity-reset.org/zh-CN")!
    private static let backupURL = URL(string: "https://resetgemini.com/data/resets.json")!

    init(session: URLSession? = nil, defaults: UserDefaults = .standard) {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 25
        self.session = session ?? URLSession(configuration: config)
        self.defaults = defaults
    }

    func load(force: Bool = false, now: Date = Date()) async -> ResetSnapshot {
        if let inFlight { return await inFlight.value }
        let task = Task { await self.fetchSnapshot(force: force, now: now) }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func readCache() -> AntigravityCachedRecord? {
        guard let bytes = defaults.data(forKey: Self.cacheKey) else { return nil }
        guard let record = try? JSONDecoder().decode(AntigravityCachedRecord.self, from: bytes),
              !record.events.isEmpty else {
            defaults.removeObject(forKey: Self.cacheKey)
            return nil
        }
        return record
    }

    private func writeCache(_ record: AntigravityCachedRecord) {
        if let bytes = try? JSONEncoder().encode(record) {
            defaults.set(bytes, forKey: Self.cacheKey)
        }
    }

    private func retryDate(forKey key: String) -> Date? {
        defaults.object(forKey: key) as? Date
    }

    private func saveRetryAfter(http: HTTPURLResponse, key: String, now: Date) {
        let value = http.value(forHTTPHeaderField: "Retry-After") ?? "60"
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        let retry = Double(value).map { now.addingTimeInterval(max(1, $0)) }
            ?? formatter.date(from: value)
            ?? now.addingTimeInterval(60)
        defaults.set(retry, forKey: key)
    }

    private func buildSnapshot(events: [ResetEvent], checkedAt: Date, generatedAt: Date, issue: String?, now: Date) -> ResetSnapshot {
        let sorted = events.sorted { $0.announcedAt > $1.announcedAt }
        let forecast = AntigravityForecastEngine.compute(events: sorted, now: now)
        let allGaps = zip(sorted, sorted.dropFirst()).map {
            $0.0.announcedAt.timeIntervalSince($0.1.announcedAt) / 86400
        }.filter { $0 > 0 }
        let avgDays = forecast?.recentMeanDays ?? (allGaps.isEmpty ? nil : allGaps.reduce(0, +) / Double(allGaps.count))
        let daysSinceLast = sorted.first.map { max(0, now.timeIntervalSince($0.announcedAt) / 86400) }
        let stats = ResetStats(
            total: sorted.count,
            lastResetAt: sorted.first?.announcedAt,
            daysSinceLast: daysSinceLast,
            avgIntervalDays: avgDays
        )
        let status = ResetStatus(latestReset: sorted.first, scheduledReset: nil, activeWatch: nil, stats: stats)
        return ResetSnapshot(
            status: status,
            history: Array(sorted.prefix(5)),
            checkedAt: checkedAt,
            generatedAt: generatedAt,
            issue: issue,
            isSample: false,
            platform: .antigravity,
            forecast: forecast
        )
    }

    private func fetchSnapshot(force: Bool, now: Date) async -> ResetSnapshot {
        let cache = readCache()
        if !force, let cache, now.timeIntervalSince(cache.checkedAt) < 60 {
            return buildSnapshot(events: cache.events, checkedAt: cache.checkedAt, generatedAt: cache.generatedAt, issue: nil, now: now)
        }

        // Primary: https://antigravity-reset.org/zh-CN
        do {
            if let retry = retryDate(forKey: Self.primaryRetryKey), retry > now {
                throw ResetFetchError.http(429)
            }
            defaults.removeObject(forKey: Self.primaryRetryKey)
            var request = URLRequest(url: Self.primaryURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
            request.setValue("text/html,application/xhtml+xml", forHTTPHeaderField: "Accept")
            request.setValue("CodexResetsMacWidget/1.5", forHTTPHeaderField: "User-Agent")
            if let etag = cache?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
            if let lm = cache?.lastModified { request.setValue(lm, forHTTPHeaderField: "If-Modified-Since") }

            let (bytes, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ResetFetchError.response }
            if http.statusCode == 429 {
                saveRetryAfter(http: http, key: Self.primaryRetryKey, now: now)
                throw ResetFetchError.http(429)
            }
            if http.statusCode == 304 {
                guard let cache else { throw ResetFetchError.missingCache }
                let updated = AntigravityCachedRecord(
                    events: cache.events,
                    generatedAt: cache.generatedAt,
                    checkedAt: now,
                    etag: http.value(forHTTPHeaderField: "ETag") ?? cache.etag,
                    lastModified: http.value(forHTTPHeaderField: "Last-Modified") ?? cache.lastModified,
                    backupEtag: cache.backupEtag
                )
                writeCache(updated)
                return buildSnapshot(events: updated.events, checkedAt: now, generatedAt: updated.generatedAt, issue: nil, now: now)
            }
            guard http.statusCode == 200, let html = String(data: bytes, encoding: .utf8) else {
                throw ResetFetchError.http(http.statusCode)
            }
            let events = try AntigravityHTMLParser.parse(html: html)
            let updated = AntigravityCachedRecord(
                events: events,
                generatedAt: now,
                checkedAt: now,
                etag: http.value(forHTTPHeaderField: "ETag"),
                lastModified: http.value(forHTTPHeaderField: "Last-Modified"),
                backupEtag: cache?.backupEtag
            )
            writeCache(updated)
            return buildSnapshot(events: events, checkedAt: now, generatedAt: now, issue: nil, now: now)
        } catch {
            // Fall through to backup source
        }

        // Backup: https://resetgemini.com/data/resets.json
        do {
            if let retry = retryDate(forKey: Self.backupRetryKey), retry > now {
                throw ResetFetchError.http(429)
            }
            defaults.removeObject(forKey: Self.backupRetryKey)
            var request = URLRequest(url: Self.backupURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("CodexResetsMacWidget/1.5", forHTTPHeaderField: "User-Agent")
            if let etag = cache?.backupEtag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }

            let (bytes, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ResetFetchError.response }
            if http.statusCode == 429 {
                saveRetryAfter(http: http, key: Self.backupRetryKey, now: now)
                throw ResetFetchError.http(429)
            }
            if http.statusCode == 304 {
                guard let cache else { throw ResetFetchError.missingCache }
                let updated = AntigravityCachedRecord(
                    events: cache.events,
                    generatedAt: cache.generatedAt,
                    checkedAt: now,
                    etag: cache.etag,
                    lastModified: cache.lastModified,
                    backupEtag: http.value(forHTTPHeaderField: "ETag") ?? cache.backupEtag
                )
                writeCache(updated)
                return buildSnapshot(events: updated.events, checkedAt: now, generatedAt: updated.generatedAt, issue: nil, now: now)
            }
            guard http.statusCode == 200 else { throw ResetFetchError.http(http.statusCode) }
            let parsed = try AntigravityBackupParser.parse(data: bytes)
            let updated = AntigravityCachedRecord(
                events: parsed.events,
                generatedAt: parsed.generatedAt,
                checkedAt: now,
                etag: cache?.etag,
                lastModified: cache?.lastModified,
                backupEtag: http.value(forHTTPHeaderField: "ETag")
            )
            writeCache(updated)
            return buildSnapshot(events: parsed.events, checkedAt: now, generatedAt: parsed.generatedAt, issue: nil, now: now)
        } catch {
            if let cache {
                return buildSnapshot(
                    events: cache.events,
                    checkedAt: cache.checkedAt,
                    generatedAt: cache.generatedAt,
                    issue: "网络暂不可用，保留上次数据",
                    now: now
                )
            }
            return ResetSnapshot(
                status: nil,
                history: [],
                checkedAt: nil,
                generatedAt: nil,
                issue: "网络暂不可用",
                isSample: false,
                platform: .antigravity,
                forecast: nil
            )
        }
    }
}

// Clock text is an absolute local time. Supply minute entries so it does not
// stay frozen between network refreshes. No network request is made per minute.
// Bound the batch to one hour: 180 rendered large entries exceeded the desktop
// host's archive limit (10,498,872 bytes) and left the entire widget blank.
enum ResetTimelineDates {
    static func dates(now: Date, snapshot: ResetSnapshot, showClock: Bool) -> [Date] {
        var dates = [now, now.addingTimeInterval(3601)]
        if showClock {
            let first = floor(now.timeIntervalSince1970 / 60) * 60 + 60
            dates += (0..<60).map { Date(timeIntervalSince1970: first + Double($0 * 60)) }
        }
        if case .scheduled(let deadline) = snapshot.phase(at: now) { dates.append(deadline) }
        if let expiry = snapshot.status?.activeWatch?.expiresAt, expiry > now { dates.append(expiry) }
        return Array(Set(dates)).sorted()
    }
}

enum ResetMenuTone: Equatable { case green, pink, cyan, neutral }
struct ResetMenuSegment: Equatable {
    let text: String
    let tone: ResetMenuTone
}
struct ResetMenuDisplay: Equatable {
    let text: String
    let tone: ResetMenuTone
    let segments: [ResetMenuSegment]

    init(text: String, tone: ResetMenuTone, segments: [ResetMenuSegment]? = nil) {
        self.text = text
        self.tone = tone
        self.segments = segments ?? [ResetMenuSegment(text: text, tone: tone)]
    }

    static func formatCountdown(_ totalSeconds: Int) -> String {
        let s = max(0, totalSeconds), days = s / 86400
        let clock = String(format: "%02d:%02d:%02d", (s % 86400) / 3600, (s % 3600) / 60, s % 60)
        return days > 0 ? "\(days)天 \(clock)" : clock
    }

    static func noticeSegment(for platform: ResetPlatform, snapshot: ResetSnapshot, now: Date, includePrefix: Bool) -> ResetMenuSegment? {
        guard !snapshot.isSample, !snapshot.isStale(at: now), let status = snapshot.status else { return nil }
        let tone: ResetMenuTone = platform == .codex ? .pink : .cyan
        let prefix = includePrefix ? "\(platform.menuPrefix) · " : ""

        if let plan = status.scheduledReset, plan.status == "scheduled" {
            if let deadline = plan.scheduledFor {
                let delta = deadline.timeIntervalSince(now)
                if delta.isFinite && delta > 0 && delta < 315_360_000 {
                    return ResetMenuSegment(text: prefix + formatCountdown(Int(ceil(delta))), tone: tone)
                }
                if delta.isFinite && delta <= 0 {
                    return ResetMenuSegment(text: prefix + "00:00:00 待确认", tone: tone)
                }
            } else {
                if let watch = status.activeWatch, let exp = watch.expiresAt, exp > now {
                    let delta = exp.timeIntervalSince(now)
                    if delta.isFinite && delta < 315_360_000 {
                        return ResetMenuSegment(text: prefix + "预告 " + formatCountdown(Int(ceil(delta))), tone: tone)
                    }
                }
                return ResetMenuSegment(text: prefix + "预告待定", tone: tone)
            }
        }

        if let watch = status.activeWatch, let exp = watch.expiresAt, exp > now {
            let delta = exp.timeIntervalSince(now)
            if delta.isFinite && delta > 0 && delta < 315_360_000 {
                let label = watch.resetChancePercent.map { "预测\($0)% " } ?? "预测窗 "
                return ResetMenuSegment(text: prefix + label + formatCountdown(Int(ceil(delta))), tone: tone)
            }
        }

        if let fc = snapshot.forecast, fc.isActionable {
            let target: Date
            let label: String
            if now < fc.nextPeakStart {
                target = fc.nextPeakStart
                label = fc.tier == .overdue ? "高概率 " : "预测窗 "
            } else if now < fc.nextPeakEnd {
                target = fc.nextPeakEnd
                label = fc.tier == .overdue ? "高概率窗内 " : "窗口内 "
            } else {
                let (_, end) = AntigravityForecastEngine.nextPeakWindow(now: now.addingTimeInterval(1))
                target = end
                label = "预测窗 "
            }
            let delta = target.timeIntervalSince(now)
            if delta.isFinite && delta > 0 && delta < 315_360_000 {
                return ResetMenuSegment(text: prefix + label + formatCountdown(Int(ceil(delta))), tone: tone)
            }
        }
        return nil
    }

    static func make(snapshot: ResetSnapshot, now: Date) -> ResetMenuDisplay {
        if let notice = noticeSegment(for: snapshot.platform, snapshot: snapshot, now: now, includePrefix: false) {
            return .init(text: notice.text, tone: notice.tone)
        }
        let stale = snapshot.isStale(at: now)
        switch snapshot.phase(at: now) {
        case .scheduled(let deadline):
            let delta = deadline.timeIntervalSince(now)
            guard delta.isFinite, delta > 0, delta < 315_360_000 else { return .init(text: "时间待确认", tone: .neutral) }
            return .init(text: (stale ? "缓存 " : "") + formatCountdown(Int(ceil(delta))), tone: .neutral)
        case .awaitingConfirmation: return .init(text: "重置待确认", tone: .neutral)
        case .unscheduledTime: return .init(text: "重置时间待定", tone: .neutral)
        case .watching, .noSchedule:
            let last = snapshot.status?.stats.lastResetAt ?? snapshot.status?.latestReset?.announcedAt
                ?? snapshot.history.map(\.announcedAt).max()
            guard let last, now.timeIntervalSince(last).isFinite,
                  now.timeIntervalSince(last) >= 0, now.timeIntervalSince(last) < 315_360_000 else {
                return .init(text: "上次重置时间未知", tone: .neutral)
            }
            let totalHours = Int(now.timeIntervalSince(last) / 3600)
            let days = totalHours / 24, hours = totalHours % 24
            return .init(text: (stale ? "缓存 · " : "") + "已重置 \(days) 天 \(hours) 小时", tone: snapshot.isSample ? .neutral : .green)
        case .unavailable: return .init(text: "重置 —", tone: .neutral)
        }
    }

    static func makeCrossPlatformAware(
        viewing: ResetPlatform,
        codex: ResetSnapshot,
        antigravity: ResetSnapshot,
        now: Date,
        acknowledged: [String]
    ) -> ResetMenuDisplay {
        let primaryNotice = noticeSegment(for: viewing, snapshot: viewing == .codex ? codex : antigravity, now: now, includePrefix: true)
        let otherNotice = noticeSegment(for: viewing.other, snapshot: viewing.other == .codex ? codex : antigravity, now: now, includePrefix: true)

        if let p = primaryNotice, let o = otherNotice {
            return ResetMenuDisplay(
                text: "\(p.text) · \(o.text)",
                tone: p.tone,
                segments: [p, ResetMenuSegment(text: " · ", tone: .neutral), o]
            )
        }
        if let notice = primaryNotice ?? otherNotice {
            return ResetMenuDisplay(text: notice.text, tone: notice.tone, segments: [notice])
        }

        let activeSnapshot = viewing == .codex ? codex : antigravity
        let base = make(snapshot: activeSnapshot, now: now)
        return ResetMenuDisplay(text: "\(viewing.menuPrefix) · \(base.text)", tone: base.tone)
    }
}

struct ResetAlertBanner: Equatable {
    enum Kind: Equatable { case explicitPlan, prediction }
    let platform: ResetPlatform
    let kind: Kind
    let key: String
    let title: String
    let isCrossPlatform: Bool
}

// Only a fresh, explicitly dated schedule or active forecast is actionable.
// Persist acknowledgements by identity/phase so updates rearm attention.
enum ResetAttention {
    static func planKey(snapshot: ResetSnapshot, now: Date) -> String? {
        guard !snapshot.isSample, !snapshot.isStale(at: now),
              let plan = snapshot.status?.scheduledReset, plan.status == "scheduled",
              let deadline = plan.scheduledFor, deadline.timeIntervalSince1970.isFinite else { return nil }
        return plan.id + "|" + String(format: "%.3f", deadline.timeIntervalSince1970)
    }
    static func pendingKey(snapshot: ResetSnapshot, now: Date, acknowledged: [String]) -> String? {
        guard let key = planKey(snapshot: snapshot, now: now), !acknowledged.contains(key) else { return nil }
        return key
    }
    static func acknowledging(_ key: String, in previous: [String]) -> [String] {
        Array((previous.filter { $0 != key } + [key]).suffix(32))
    }

    static func platformAlert(for platform: ResetPlatform, snapshot: ResetSnapshot, now: Date) -> (kind: ResetAlertBanner.Kind, key: String, title: String)? {
        guard !snapshot.isSample, !snapshot.isStale(at: now) else { return nil }
        if let key = planKey(snapshot: snapshot, now: now) {
            let scopedKey = platform == .codex ? key : "agPlan|" + key
            return (.explicitPlan, scopedKey, "\(platform.shortTitle) 计划重置")
        }
        if platform == .codex,
           let watch = snapshot.status?.activeWatch,
           let expiresAt = watch.expiresAt,
           expiresAt > now {
            let key = "codexWatch|\(watch.level ?? "w")|\(Int(expiresAt.timeIntervalSince1970))"
            let title: String
            if let pct = watch.resetChancePercent {
                title = "Codex 重置预测 · \(pct)%"
            } else {
                title = "Codex 重置预测观察"
            }
            return (.prediction, key, title)
        }
        if platform == .antigravity,
           let fc = snapshot.forecast,
           fc.isActionable,
           let latestID = snapshot.status?.latestReset?.id {
            let key = "agForecast|\(latestID)|\(fc.tier.rawValue)"
            let title = fc.tier == .overdue ? "反重力高概率重置预测" : "反重力已入预测窗口"
            return (.prediction, key, title)
        }
        return nil
    }

    static func resolveBanner(
        viewing: ResetPlatform,
        codex: ResetSnapshot,
        antigravity: ResetSnapshot,
        now: Date,
        acknowledged: [String]
    ) -> ResetAlertBanner? {
        let primarySnapshot = viewing == .codex ? codex : antigravity
        if let alert = platformAlert(for: viewing, snapshot: primarySnapshot, now: now),
           !acknowledged.contains(alert.key) {
            return ResetAlertBanner(platform: viewing, kind: alert.kind, key: alert.key, title: alert.title, isCrossPlatform: false)
        }
        let other = viewing.other
        let otherSnapshot = other == .codex ? codex : antigravity
        if let alert = platformAlert(for: other, snapshot: otherSnapshot, now: now),
           !acknowledged.contains(alert.key) {
            return ResetAlertBanner(platform: other, kind: alert.kind, key: alert.key, title: alert.title, isCrossPlatform: true)
        }
        return nil
    }
}
