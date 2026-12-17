import Foundation

let resetsWebsite = URL(string: "https://codex-resets.com/zh-CN")!
let antigravityWebsite = URL(string: "https://resetwhen.com/zh")!
let antigravityFeedURL = URL(string: "https://resetwhen.com/rss.xml")!
let nextResetFeedURL = URL(string: "https://nextreset.net/api/gemini")!
let antigravityHistoryURL = URL(string: "https://antigravity-reset.org/zh-CN")!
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
    var sourceCredit: String { self == .codex ? "Codex Resets ↗" : "ResetWhen ↗" }
    var websiteCaption: String { self == .codex ? "数据：\(sourceCredit)" : "预测：\(sourceCredit)" }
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
        if url == antigravityWebsite || url == antigravityHistoryURL || url == ResetPlatform.antigravity.widgetRouteURL {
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
    var sourceURL: String? = nil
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

struct ResetIntervalStats: Equatable {
    let medianDays: Double
    let recentMeanDays: Double
}

enum ResetPhase: Equatable {
    case scheduled(Date), awaitingConfirmation, unscheduledTime, watching, noSchedule, unavailable
}

struct ForecastGrades: Codable {
    let day: String
    let three: String
    let five: String
    var text: String { "24h " + day + " · 3天 " + three + " · 5天 " + five }
}

struct ResetSnapshot {
    var status: ResetStatus?
    var history: [ResetEvent]
    var checkedAt: Date?
    var generatedAt: Date?
    var issue: String?
    var isSample = false
    var platform: ResetPlatform = .codex
    var intervalStats: ResetIntervalStats? = nil
    var bulletinAvailable = true
    var grades: ForecastGrades?
    var likelihoodAt: Date?
    var likelihoodCached = false
    var heartPace = "爱心待更新"
    var heartEvidence: String?

    func visibleGrades(at now: Date) -> ForecastGrades? {
        // The macOS minute timeline may precede a just-completed fetch by up to 60 seconds.
        guard let likelihoodAt, (-60..<86400).contains(now.timeIntervalSince(likelihoodAt)) else { return nil }
        return grades
    }

    func gradesAreCached(at now: Date) -> Bool {
        likelihoodCached || likelihoodAt.map { now.timeIntervalSince($0) > 3600 } == true
    }

    func likelihoodText(at now: Date) -> String {
        guard let grades = visibleGrades(at: now) else { return "24h / 3天 / 5天 等级待更新" }
        return grades.text + (gradesAreCached(at: now) ? "（缓存）" : "")
    }

    static let empty = ResetSnapshot(status: nil, history: [], checkedAt: nil, generatedAt: nil, issue: nil)
    static func empty(for platform: ResetPlatform) -> ResetSnapshot {
        ResetSnapshot(status: nil, history: [], checkedAt: nil, generatedAt: nil, issue: nil, isSample: false, platform: platform, intervalStats: nil)
    }

    var announcedPlan: ScheduledReset? {
        guard let plan = status?.scheduledReset, plan.status == "scheduled" else { return nil }
        return plan
    }

    func freshPlan(at now: Date) -> ScheduledReset? {
        guard !isSample, !isStale(at: now) else { return nil }
        return announcedPlan
    }

    func phase(at now: Date) -> ResetPhase {
        guard let status else { return .unavailable }
        if let scheduled = announcedPlan {
            guard let deadline = scheduled.scheduledFor else { return .unscheduledTime }
            return deadline > now ? .scheduled(deadline) : .awaitingConfirmation
        }
        if let watch = status.activeWatch, let expiresAt = watch.expiresAt, expiresAt > now { return .watching }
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
                intervalStats: nil
            )
        } else {
            let source = ResetSource(type: "x_post", author: "_mohansolo", url: "https://x.com/_mohansolo/status/2129336314948681895")
            let offsets = [4.6, 8.6, 13.3, 16.7, 19.2, 21.7]
            let types = ["ag_gemini", "ag_gemini", "ag_multi", "ag_gemini", "ag_all", "ag_gemini"]
            let events = offsets.enumerated().map { index, days in
                ResetEvent(id: "ag-sample-\(index)", resetType: types[index], announcedAt: now.addingTimeInterval(-days * 86400), source: source)
            }
            let intervals = ResetIntervalStats.compute(events: events)
            return ResetSnapshot(
                status: ResetStatus(
                    latestReset: events[0],
                    scheduledReset: nil,
                    activeWatch: nil,
                    stats: ResetStats(total: 16, lastResetAt: events[0].announcedAt, daysSinceLast: 4.6, avgIntervalDays: intervals?.recentMeanDays)
                ),
                history: Array(events.prefix(3)),
                checkedAt: now,
                generatedAt: now,
                issue: nil,
                isSample: true,
                platform: .antigravity,
                intervalStats: intervals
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

    #if UNIFIED_DESK
    // Two independent stores decode concurrently. Keep the mutable Foundation
    // formatters private and serialize their use, including their lazy setup.
    private final class DateParser: @unchecked Sendable {
        private let lock = NSLock()
        private let fractional = ISO8601DateFormatter()
        private let plain = ISO8601DateFormatter()

        init() {
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            plain.formatOptions = [.withInternetDateTime]
        }

        func parse(_ text: String) -> Date? {
            lock.withLock { fractional.date(from: text) ?? plain.date(from: text) }
        }
    }
    private static let dateParser = DateParser()
    #endif

    static func parseISO8601(_ text: String) -> Date? {
        #if UNIFIED_DESK
        return dateParser.parse(text)
        #else
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = fractional.date(from: text) { return value }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
        #endif
    }
}

extension ResetIntervalStats {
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

    static func compute(events: [ResetEvent]) -> ResetIntervalStats? {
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
        return ResetIntervalStats(medianDays: median, recentMeanDays: mean)
    }
}

private struct TrackerCache<Value: Codable>: Codable {
    var value: Value
    var etag: String?
    var checkedAt: Date
    var failed: Bool
}

struct HeartReading: Codable {
    let cycle: String
    let count: Int

    static func read(_ data: Data) throws -> Self {
        guard data.count < 262_144, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cycle = (json["cycle_id"] ?? json["cycle"]) as? String, !cycle.isEmpty, cycle.count < 128,
              let count = json["count"] as? Int, (0...9_007_199_254_740_991).contains(count) else { throw ResetFetchError.invalidPayload }
        return Self(cycle: cycle, count: count)
    }
}

struct HeartPaceHistory: Codable {
    struct Point: Codable { let at: Date; let count: Int }
    struct Day: Codable { let at: Date; let band: Int }
    var cycle = ""
    var points: [Point] = []
    var days: [Day] = []
    var previousCycles: [String] = []

    // Anchor at most one observation per 24h. A reset may label at most one observation.
    mutating func record(_ reading: HeartReading, at time: Date, eligible: Bool) {
        if let last = points.last, time <= last.at { return }
        if reading.cycle != cycle {
            guard !previousCycles.contains(reading.cycle) else { return }
            if !cycle.isEmpty { previousCycles = Array((previousCycles + [cycle]).suffix(16)) }
            cycle = reading.cycle
            points = []
        }
        if let last = points.last, reading.count < last.count || time.timeIntervalSince(last.at) < 240 { return }
        points.removeAll { time.timeIntervalSince($0.at) > 5_400 }
        points.append(Point(at: time, count: reading.count))
        days.removeAll { time.timeIntervalSince($0.at) > 90 * 86_400 }
        if eligible, let rate = hourly, time.timeIntervalSince(days.last?.at ?? .distantPast) >= 86_400 {
            days.append(Day(at: time, band: Self.band(rate)))
        }
    }

    // Compare two real readings 45–75 minutes apart within the same counter cycle.
    private var hourly: Double? {
        guard let end = points.last else { return nil }
        let candidates = points.filter { (2700...4500).contains(end.at.timeIntervalSince($0.at)) }
        guard let start = candidates.min(by: { abs(end.at.timeIntervalSince($0.at) - 3600) < abs(end.at.timeIntervalSince($1.at) - 3600) }) else { return nil }
        return Double(end.count - start.count) * 3600 / end.at.timeIntervalSince(start.at)
    }

    private static func band(_ rate: Double) -> Int { rate < 1 ? -1 : Int(floor(log2(rate))) }

    func summary(at now: Date, resetDates: [Date], coverage: Bool, failed: Bool) -> (String, String?) {
        guard let end = points.last, (0..<1800).contains(now.timeIntervalSince(end.at)) else { return ("爱心待更新", nil) }
        let cache = failed || now.timeIntervalSince(end.at) > 900 ? "（缓存）" : ""
        guard let rate = hourly else {
            if let start = points.first, end.at.timeIntervalSince(start.at) >= 240, end.at.timeIntervalSince(start.at) < 2700 {
                return ("♥ 近\(Int(end.at.timeIntervalSince(start.at) / 60))分 +\(end.count - start.count)" + cache, nil)
            }
            return ("爱心采样中" + cache, nil)
        }
        let pace = "♥ 约\(Int(rate.rounded()))/时" + cache
        guard coverage, !failed, let first = resetDates.min() else { return (pace, nil) }
        let settled = days.filter { $0.at >= first && now.timeIntervalSince($0.at) >= 86_400 }
        func followed(_ day: Day) -> Bool { resetDates.contains { $0 > day.at && $0.timeIntervalSince(day.at) <= 86_400 } }
        let same = settled.filter { $0.band == Self.band(rate) }
        let positives = settled.filter(followed).count
        guard same.count >= 10, positives >= 3, settled.count - positives >= 3 else { return (pace, nil) }
        return (pace, "同频次日重置 \(same.filter(followed).count)/\(same.count)")
    }
}

struct ResetWhenBulletin: Codable {
    let events: [ResetEvent]
    let plan: ScheduledReset?

    var cancelledAt: Date? = nil

    static func teamPost(_ raw: String?) -> URL? {
        guard let url = ResetNavigation.originalPostURL(raw),
              let author = url.pathComponents.dropFirst().first?.lowercased(),
              ["_mohansolo", "_anshulr", "antigravity", "googleaidevs"].contains(author) else { return nil }
        return url
    }

    static func read(_ data: Data, now: Date) throws -> Self {
        guard !data.isEmpty, data.count <= 1_000_000,
              let text = String(data: data, encoding: .utf8),
              !text.localizedCaseInsensitiveContains("<!DOCTYPE") else { throw ResetFetchError.invalidPayload }
        let xml = try XMLDocument(data: data, options: [.nodeLoadExternalEntitiesNever])
        guard xml.rootElement()?.name == "rss" else { throw ResetFetchError.invalidPayload }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        var completed = [ResetEvent]()
        var plans = [ScheduledReset]()
        var seen = Set<String>()
        var cancelledAt: Date?
        for case let item as XMLElement in try xml.nodes(forXPath: "/rss/channel/item") {
            func field(_ name: String) -> String {
                item.elements(forName: name).first?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            }
            guard let link = teamPost(field("link")),
                  let author = link.pathComponents.dropFirst().first?.lowercased(),
                  let date = formatter.date(from: field("pubDate")), date <= now,
                  seen.insert(link.lastPathComponent).inserted else { continue }
            let id = link.lastPathComponent
            let category = field("category").lowercased()
            let description = field("description")
            let summary = (description.components(separatedBy: " | ").first ?? "").lowercased()
            guard !["forecast", "prediction", "rumor", "watch"].contains(category) else { continue }
            let source = ResetSource(type: "x_post", author: author, url: link.absoluteString)
            if category == "full_reset" {
                let scope = description.lowercased().components(separatedBy: "models: ").dropFirst().first?.components(separatedBy: "|").first ?? ""
                let type = scope.contains("all") ? "ag_all" : scope.contains(",") ? "ag_multi" : "ag_gemini"
                completed.append(ResetEvent(id: id, resetType: type, announcedAt: date, source: source))
            }
            let title = field("title").lowercased()
            let copy = title + ". " + summary
            if copy.range(of: #"(?:cancel(?:led|ed|ling)|call(?:ed)? off)\b[^.!?]{0,50}\breset\b|\breset\b[^.!?]{0,35}\b(?:cancelled|canceled|called off)\b|取消.{0,12}重置"#, options: .regularExpression) != nil {
                cancelledAt = max(cancelledAt ?? date, date)
                continue
            }
            guard let statement = commitment(in: copy) else { continue }
            let deadline = ResetJSON.parseISO8601(field("scheduledFor")) ?? explicitTime(in: statement)
            plans.append(ScheduledReset(id: id, status: "scheduled", resetType: "ag_gemini", announcedAt: date, scheduledFor: deadline, sourceURL: link.absoluteString))
        }
        completed.sort { $0.announcedAt > $1.announcedAt }
        guard !completed.isEmpty || !plans.isEmpty || cancelledAt != nil else { throw ResetFetchError.invalidPayload }
        let last = completed.first?.announcedAt ?? .distantPast
        let plan = plans.filter { $0.announcedAt >= last && $0.announcedAt > (cancelledAt ?? .distantPast) }
            .max { $0.announcedAt < $1.announcedAt }
        return Self(events: completed, plan: plan, cancelledAt: cancelledAt)
    }

    private static func commitment(in text: String) -> String? {
        let uncertain = #"\b(?:not|no|never|won['’]t|cannot|can['’]t|maybe|might|may|could|possibly|hope|rumou?r|if|prediction|unconfirmed|unlikely|denied|denies|whether|estimate[ds]?)\b|没有|不会|可能|猜测|尚未|如果|未确认"#
        let unrelated = #"\breset\s+(?:(?:the|your|a|our|its)\s+)?(?:cache|password|device|token|settings|timer|connection)\b|\b(?:rolling window|resets? automatically|every (?:five|5) hours)\b"#
        let future = #"\b(?:will|['’]ll|going to|plans? to)\s+(?:(?:also|again)\s+)?(?:reset\b|(?:issue|perform|do|trigger|roll out)\s+(?:a |another |the )?(?:quota )?reset\b)|\b(?:promis(?:e|ed)|announc(?:e|ed)|preview(?:ed)?|confirm(?:s|ed)?)\s+(?:a |an |the )?(?:upcoming|follow[- ]up|forthcoming|planned|future|another)\b[^.!?]{0,45}\breset\b|\b(?:quotas?|limits?)\s+will\s+(?:be\s+)?reset\b|\breset\s+(?:is scheduled for|will (?:occur|happen|take place))\b|(?:承诺|预告|确认将|宣布将).{0,26}重置"#
        return text.lowercased().components(separatedBy: CharacterSet(charactersIn: ".!?\n。！？")).first { sentence in
            sentence.range(of: uncertain, options: .regularExpression) == nil &&
            sentence.range(of: unrelated, options: .regularExpression) == nil &&
            sentence.range(of: future, options: .regularExpression) != nil
        }
    }

    private static func explicitTime(in sentence: String) -> Date? {
        let pattern = #"\b(\d{4}-\d{2}-\d{2})[t ](\d{2}:\d{2})(?::(\d{2}))?\s*(z|utc|gmt|[+-]\d{2}:\d{2})\b"#
        guard let expression = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = expression.firstMatch(in: sentence, range: NSRange(sentence.startIndex..., in: sentence)) else { return nil }
        func part(_ index: Int) -> String { Range(match.range(at: index), in: sentence).map { String(sentence[$0]) } ?? "" }
        let zone = part(4)
        return ResetJSON.parseISO8601(part(1) + "T" + part(2) + ":" + (part(3).isEmpty ? "00" : part(3)) +
                                    (["z", "utc", "gmt"].contains(zone.lowercased()) ? "Z" : zone))
    }

    static func nextReset(_ data: Data, now: Date) throws -> Self {
        guard data.count <= 2_000_000,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["product"] as? String == "google_gemini", json["active_preview"] != nil,
              let rows = json["data"] as? [[String: Any]], let latest = json["latest_reset"] as? [String: Any]
        else { throw ResetFetchError.invalidPayload }
        func entry(_ row: [String: Any]) -> (URL, Date)? {
            guard let url = teamPost(row["sourceUrl"] as? String),
                  let date = ResetJSON.parseISO8601(row["announcedAt"] as? String ?? ""), date <= now else { return nil }
            return (url, date)
        }
        var seen = Set<String>()
        let events: [ResetEvent] = ([latest] + rows).compactMap { row in
            guard row["kind"] as? String == "reset", let (url, date) = entry(row),
                  seen.insert(url.lastPathComponent).inserted else { return nil }
            return ResetEvent(id: url.lastPathComponent, resetType: "ag_gemini", announcedAt: date,
                              source: .init(type: "x_post", author: row["author"] as? String, url: url.absoluteString))
        }.sorted { $0.announcedAt > $1.announcedAt }
        guard let last = events.first else { throw ResetFetchError.invalidPayload }
        var plan: ScheduledReset?
        if let item = json["active_preview"] as? [String: Any],
           item["kind"] as? String == "preview", let (url, date) = entry(item), date >= last.announcedAt,
           let sentence = commitment(in: item["rawText"] as? String ?? "") {
            plan = ScheduledReset(id: url.lastPathComponent, status: "scheduled", resetType: "ag_gemini", announcedAt: date,
                                  scheduledFor: explicitTime(in: sentence), sourceURL: url.absoluteString)
        }
        return Self(events: events, plan: plan)
    }

    static func likelihood(_ data: Data) throws -> ForecastGrades {
        guard data.count <= 3_000_000, let html = String(data: data, encoding: .utf8) else { throw ResetFetchError.invalidPayload }
        // Read only only the three visible horizon rows in the likelihood panel.
        let visible = html.replacingOccurrences(of: #"(?is)<!--.*?-->|<script\b[^>]*>.*?</script\s*>|<style\b[^>]*>.*?</style\s*>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "<[^>]+>|&nbsp;|&#160;", with: " ", options: .regularExpression)
        guard let start = visible.range(of: "官方额外全员重置可能性") else { throw ResetFetchError.invalidPayload }
        let section = String(visible[start.upperBound...].prefix(900))
        func grade(_ horizon: String) throws -> String {
            let levels = #"(极低|很低|较低|偏低|低|中等偏高|中等偏低|中等|一般|较高|偏高|很高|极高|高)(?=\s|$)"#
            let regex = try NSRegularExpression(pattern: horizon + levels)
            guard let match = regex.firstMatch(in: section, range: NSRange(section.startIndex..., in: section)),
                  let found = Range(match.range(at: 1), in: section) else { throw ResetFetchError.invalidPayload }
            return String(section[found])
        }
        let dayHorizon = #"\s*天内\s*(?:[（(][^（）()]{0,40}[）)])?\s*"#
        return try ForecastGrades(day: grade(#"24\s*小时(?:内)?\s*[）)]?\s*"#),
                                  three: grade("3" + dayHorizon), five: grade("5" + dayHorizon))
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
    #if UNIFIED_DESK
    func shutdown() {
        inFlight?.cancel()
        session.invalidateAndCancel()
    }
    #endif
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
    #if UNIFIED_DESK
    func shutdown() {
        inFlight?.cancel()
        session.invalidateAndCancel()
    }
    #endif

    private static let cacheKey = "antigravity-v1-events"
    private static let primaryRetryKey = "antigravity-retry-primary"
    private static let backupRetryKey = "antigravity-retry-backup"
    private static let primaryURL = antigravityHistoryURL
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
        let task = Task { await self.monitoredSnapshot(force: force, now: now) }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }

    private func trackerValue<Value: Codable>(
        _ key: String, url: URL, accept: String, lifetime: TimeInterval, force: Bool, now: Date,
        parse: (Data) throws -> Value
    ) async -> TrackerCache<Value>? {
        let storageKey = "resetwhen-v1-" + key
        var cache = defaults.data(forKey: storageKey).flatMap { try? JSONDecoder().decode(TrackerCache<Value>.self, from: $0) }
        let retryKey = storageKey + "-retry"
        if let retry = retryDate(forKey: retryKey), retry > now {
            cache?.failed = true
            return cache
        }
        if !force, let cache, !cache.failed, (0..<lifetime).contains(now.timeIntervalSince(cache.checkedAt)) { return cache }
        do {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
            request.setValue(accept, forHTTPHeaderField: "Accept")
            if let tag = cache?.etag { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ResetFetchError.response }
            if http.statusCode == 429 { saveRetryAfter(http: http, key: retryKey, now: now) }
            let value: Value
            switch http.statusCode {
            case 200: value = try parse(data)
            case 304:
                guard let cache else { throw ResetFetchError.missingCache }
                value = cache.value
            default: throw ResetFetchError.http(http.statusCode)
            }
            let saved = TrackerCache(value: value, etag: http.value(forHTTPHeaderField: "ETag") ?? (http.statusCode == 304 ? cache?.etag : nil), checkedAt: now, failed: false)
            defaults.set(try JSONEncoder().encode(saved), forKey: storageKey)
            defaults.removeObject(forKey: retryKey)
            return saved
        } catch {
            if retryDate(forKey: retryKey).map({ $0 > now }) != true { defaults.set(now.addingTimeInterval(60), forKey: retryKey) }
            cache?.failed = true
            return cache
        }
    }

    private func monitoredSnapshot(force: Bool, now: Date) async -> ResetSnapshot {
        async let hearts = trackerValue("hearts", url: URL(string: "https://resetgemini.com/api/nudge")!, accept: "application/json", lifetime: 300, force: force, now: now, parse: HeartReading.read)
        async let rating = trackerValue("grades", url: antigravityWebsite, accept: "text/html", lifetime: 900, force: force, now: now, parse: ResetWhenBulletin.likelihood)
        async let secondary = trackerValue("nextreset", url: nextResetFeedURL, accept: "application/json", lifetime: 300, force: force, now: now) { try ResetWhenBulletin.nextReset($0, now: now) }
        let rss = await trackerValue("feed", url: antigravityFeedURL, accept: "application/rss+xml, application/xml, text/xml", lifetime: 300, force: force, now: now) { try ResetWhenBulletin.read($0, now: now) }
        let sources = [rss, await secondary].compactMap { $0 }
        let fresh = sources.filter { !$0.failed }
        var seen = Set<String>()
        let history = sources.flatMap { $0.value.events }.filter { seen.insert($0.id).inserted }
        var snapshot: ResetSnapshot
        if !history.isEmpty, let checked = (fresh.isEmpty ? sources : fresh).map(\.checkedAt).max() {
            snapshot = buildSnapshot(events: history, checkedAt: checked, generatedAt: checked,
                                     issue: fresh.isEmpty ? "预告来源暂未更新" : nil, now: now)
        } else {
            snapshot = await fetchSnapshot(force: force, now: now)
        }
        let last = snapshot.status?.latestReset?.announcedAt ?? .distantPast
        let cancelled = sources.compactMap { $0.value.cancelledAt }.max() ?? .distantPast
        if let plan = fresh.compactMap({ $0.value.plan }).filter({ $0.announcedAt >= last && $0.announcedAt > cancelled })
            .sorted(by: { $0.announcedAt == $1.announcedAt ? $0.scheduledFor != nil && $1.scheduledFor == nil : $0.announcedAt > $1.announcedAt }).first {
            let status = snapshot.status
            snapshot.status = ResetStatus(latestReset: status?.latestReset, scheduledReset: plan, activeWatch: nil,
                                         stats: status?.stats ?? ResetStats(total: 0, lastResetAt: nil, daysSinceLast: nil, avgIntervalDays: nil))
            snapshot.checkedAt = fresh.map(\.checkedAt).max()
            snapshot.generatedAt = snapshot.checkedAt
            snapshot.issue = nil
        }
        snapshot.bulletinAvailable = !fresh.isEmpty
        if let rating = await rating {
            snapshot.grades = rating.value
            snapshot.likelihoodAt = rating.checkedAt
            snapshot.likelihoodCached = rating.failed
        }
        let heartKey = "antigravity-heart-pace-v1"
        var log = defaults.data(forKey: heartKey).flatMap { try? JSONDecoder().decode(HeartPaceHistory.self, from: $0) } ?? HeartPaceHistory()
        let reading = await hearts
        let dates = history.map(\.announcedAt)
        if let reading, !reading.failed, log.points.last?.at != reading.checkedAt {
            let eligible = !fresh.isEmpty && snapshot.announcedPlan == nil && dates.max().map { now.timeIntervalSince($0) > 3600 } == true
            log.record(reading.value, at: reading.checkedAt, eligible: eligible)
            if let data = try? JSONEncoder().encode(log) { defaults.set(data, forKey: heartKey) }
        }
        (snapshot.heartPace, snapshot.heartEvidence) = log.summary(at: now, resetDates: dates, coverage: !fresh.isEmpty, failed: reading?.failed != false)
        return snapshot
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
        let sorted = events.filter { $0.announcedAt <= now }.sorted { $0.announcedAt > $1.announcedAt }
        let intervals = ResetIntervalStats.compute(events: sorted)
        let allGaps = zip(sorted, sorted.dropFirst()).map {
            $0.0.announcedAt.timeIntervalSince($0.1.announcedAt) / 86400
        }.filter { $0 > 0 }
        let avgDays = intervals?.recentMeanDays ?? (allGaps.isEmpty ? nil : allGaps.reduce(0, +) / Double(allGaps.count))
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
            intervalStats: intervals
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
                intervalStats: nil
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
        guard let plan = snapshot.freshPlan(at: now) else { return nil }
        let tone: ResetMenuTone = platform == .codex ? .pink : .cyan
        let prefix = includePrefix ? "\(platform.menuPrefix) · " : ""
        guard let deadline = plan.scheduledFor else {
            return ResetMenuSegment(text: prefix + "预告待定", tone: tone)
        }
        let seconds = deadline.timeIntervalSince(now)
        guard seconds.isFinite, seconds < 315_360_000 else { return nil }
        let text = seconds > 0 ? formatCountdown(Int(ceil(seconds))) : "00:00:00 待确认"
        return ResetMenuSegment(text: prefix + text, tone: tone)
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
    let platform: ResetPlatform
    let key: String
    let title: String
    let isCrossPlatform: Bool
}

// Keep the dated key format so existing acknowledgements survive an upgrade.
enum ResetAttention {
    static func planKey(snapshot: ResetSnapshot, now: Date) -> String? {
        guard let plan = snapshot.freshPlan(at: now) else { return nil }
        guard let deadline = plan.scheduledFor else { return plan.id + "|undated" }
        guard deadline.timeIntervalSince1970.isFinite else { return nil }
        return plan.id + "|" + String(format: "%.3f", deadline.timeIntervalSince1970)
    }
    static func pendingKey(snapshot: ResetSnapshot, now: Date, acknowledged: [String]) -> String? {
        guard let key = planKey(snapshot: snapshot, now: now), !acknowledged.contains(key) else { return nil }
        return key
    }
    static func acknowledging(_ key: String, in previous: [String]) -> [String] {
        Array((previous.filter { $0 != key } + [key]).suffix(32))
    }

    static func platformAlert(for platform: ResetPlatform, snapshot: ResetSnapshot, now: Date) -> (key: String, title: String)? {
        guard let key = planKey(snapshot: snapshot, now: now) else { return nil }
        let scopedKey = platform == .codex ? key : "agPlan|" + key
        return (scopedKey, "\(platform.shortTitle) 已公布重置计划")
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
            return ResetAlertBanner(platform: viewing, key: alert.key, title: alert.title, isCrossPlatform: false)
        }
        let other = viewing.other
        let otherSnapshot = other == .codex ? codex : antigravity
        if let alert = platformAlert(for: other, snapshot: otherSnapshot, now: now),
           !acknowledged.contains(alert.key) {
            return ResetAlertBanner(platform: other, key: alert.key, title: alert.title, isCrossPlatform: true)
        }
        return nil
    }
}
