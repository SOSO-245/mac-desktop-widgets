import Foundation

/// A raw Monitoring delta, not an invoice. Output counters do not carry a tier.
struct GoogleMeterPoint: Codable, Equatable {
    let end: Date
    let model: String
    let kind: String
    let tokens: Int64
    let modality: String
}

struct GoogleTrend: Codable {
    let hourly: [UsagePoint]
    let weekly: [UsagePoint]
    let note: String?
    // Optional for caches written before metering was introduced.
    var metering: [GoogleMeterPoint]? = nil
    var meteringStart: Date? = nil
}

/// Project-scoped GenerateContent counters from Google Cloud Monitoring.
/// https://docs.cloud.google.com/monitoring/api/metrics_gcp_d_h#generativelanguage
struct GoogleMonitoring {
    private static let prefix = "generativelanguage.googleapis.com/"
    private static let output = prefix + "generate_content_usage_output_token_count"
    private static let inputs = ["paid_tier", "paid_tier_2", "paid_tier_3", "free_tier"].map {
        prefix + "quota/generate_content_\($0)_input_token_count/usage"
    }
    private let session: URLSession

    init(session: URLSession? = nil) {
        if let session { self.session = session; return }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    static func validProject(_ project: String) -> Bool {
        guard project.utf8.count <= 30 else { return false }
        if let number = Int64(project), number > 0, String(number) == project { return true }
        return project.range(of: #"\A[a-z][a-z0-9-]{4,28}[a-z0-9]\z"#, options: .regularExpression) != nil
    }

    func usage(project: String, accessToken: String, now: Date, since: Date? = nil) async throws -> GoogleTrend {
        guard Self.validProject(project) else { throw APIProblem(message: "请填写有效的 Google Cloud 项目 ID 或项目号") }
        guard !accessToken.isEmpty, accessToken.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw APIProblem(message: "Google 授权无效，请重新连接")
        }
        let chartStart = Month.calendar.startOfDay(for: now).addingTimeInterval(-6 * 86400)
        let start = max(now.addingTimeInterval(-30 * 86400), min(chartStart, since ?? chartStart))
        let last24 = floor(now.timeIntervalSince1970 / 3600) * 3600 - 23 * 3600
        let deadline = Date().addingTimeInterval(45)
        var inputs = [Date: Int64](), outputs = [Date: Int64]()
        var samples = [MeterKey: Int64]()
        var ambiguous = false, missing = 0
        var alternateID: String?
        // One metric per GET. Retain raw deltas so the current partial hour and
        // both UTC windows can share one query, independent of refresh time.
        for metric in [Self.output] + Self.inputs {
            var counts = [SeriesKey: [String: Deltas]]()
            let kind = metric == Self.output ? "output" : (metric.contains("_free_tier_") ? "free" : "paid")
            var cursor: String?, seen = Set<String>()
            repeat {
                try Task.checkCancellation()
                let request = try Self.request(project: project, metric: metric, token: accessToken,
                                               start: start, end: now, cursor: cursor, deadline: deadline)
                guard let page = try await fetch(request) else {
                    guard cursor == nil else { throw APIProblem(message: "Google 监测分页中断") }
                    missing += 1
                    break
                }
                for series in page.timeSeries ?? [] {
                    try series.add(to: &counts, metric: metric, project: project, alternateID: &alternateID, start: start, end: now)
                }
                cursor = page.nextPageToken
                if let cursor, !cursor.isEmpty {
                    guard cursor.utf8.count <= 8192, seen.count < 31, seen.insert(cursor).inserted else {
                        throw APIProblem(message: "Google 监测分页异常，未采用不完整数据")
                    }
                }
            } while cursor?.isEmpty == false
            for (key, limits) in counts {
                // The same tokens can be charged against several quota limits.
                // Select one whole limit per hour, keeping the most granular
                // timeline on ties. Pointwise maxima would double-count a
                // minute series and a coarser series ending at different times.
                guard let selected = limits.max(by: {
                    ($0.value.total, $0.value.points.count, $0.key) <
                    ($1.value.total, $1.value.points.count, $1.key)
                })?.value else { continue }
                let count = selected.total
                if limits.values.contains(where: { $0.total != count }) { ambiguous = true }
                let model = key.labels["model"] ?? ""
                let modality = key.labels[kind == "output" ? "output_modality" : "input_modality"] ?? ""
                guard model.utf8.count <= 256, modality.utf8.count <= 64 else {
                    throw APIProblem(message: "Google 监测模型或模态字段异常")
                }
                for (end, value) in selected.points {
                    let id = MeterKey(end: end, model: model, kind: kind, modality: modality)
                    try Self.add(value, to: &samples[id, default: 0])
                    guard samples.count <= 240_000 else { throw APIProblem(message: "Google 计量数据过多，请缩短校准周期") }
                }
                guard key.hour >= chartStart else { continue }
                if metric == Self.output { try Self.add(count, to: &outputs[key.hour, default: 0]) }
                else { try Self.add(count, to: &inputs[key.hour, default: 0]) }
            }
        }

        guard missing < Self.inputs.count + 1 else {
            throw APIProblem(message: "未找到 Google Cloud 项目或监测指标")
        }
        var hourly = [UsagePoint](), daily = [Date: Int64](), weekTotal: Int64 = 0
        let hours = Set(inputs.keys).union(outputs.keys)
        for hour in hours.sorted() {
            var tokens = inputs[hour] ?? 0
            try Self.add(outputs[hour] ?? 0, to: &tokens)
            try Self.add(tokens, to: &weekTotal) // Also protect chart totals from overflow.
            try Self.add(tokens, to: &daily[Month.calendar.startOfDay(for: hour), default: 0])
            if hour.timeIntervalSince1970 >= last24 {
                hourly.append(UsagePoint(date: hour, tokens: tokens, requests: 0))
            }
        }
        let weekly = daily.map { UsagePoint(date: $0.key, tokens: $0.value, requests: 0) }.sorted { $0.date < $1.date }
        var notes = [String]()
        if hours.isEmpty { notes.append("近 7 天未收到 Gemini 监测数据") }
        else if inputs.isEmpty { notes.append("缺少输入指标，仅显示输出") }
        else if outputs.isEmpty { notes.append("缺少输出指标，仅显示输入") }
        else if inputs.keys != outputs.keys { notes.append("部分小时仅有输入或输出指标") }
        if missing > 0 { notes.append("部分 Google 监测指标不可用") }
        if ambiguous { notes.append("同一小时的配额计数不同，已取最大值") }
        try Task.checkCancellation()
        let points = samples.map { key, tokens in
            GoogleMeterPoint(end: key.end, model: key.model, kind: key.kind, tokens: tokens, modality: key.modality)
        }.sorted {
            ($0.end, $0.model, $0.kind, $0.modality) < ($1.end, $1.model, $1.kind, $1.modality)
        }
        return GoogleTrend(hourly: hourly, weekly: weekly, note: notes.isEmpty ? nil : notes.joined(separator: " · "),
                           metering: points, meteringStart: start)
    }

    private static func add(_ value: Int64, to total: inout Int64) throws {
        guard value >= 0, total <= Int64.max - value else { throw APIProblem(message: "Google Token 计数异常") }
        total += value
    }

    private static func request(project: String, metric: String, token: String, start: Date, end: Date,
                                cursor: String?, deadline: Date) throws -> URLRequest {
        let timeout = min(15, deadline.timeIntervalSinceNow)
        guard timeout > 0 else { throw APIProblem(message: "Google 监测请求超时") }
        // A scoping project may monitor other projects. Always constrain the
        // project selector, including when the user supplied its numeric ID.
        let selector = Int64(project) == nil ? "\"\(project)\"" : project
        var url = URLComponents(string: "https://monitoring.googleapis.com/v3/projects/\(project)/timeSeries")!
        url.queryItems = [
            URLQueryItem(name: "filter", value: "project = \(selector) AND metric.type = \"\(metric)\""),
            URLQueryItem(name: "interval.startTime", value: start.ISO8601Format()),
            URLQueryItem(name: "interval.endTime", value: end.ISO8601Format()),
            URLQueryItem(name: "view", value: "FULL"),
            URLQueryItem(name: "pageSize", value: "10000")
        ]
        if let cursor {
            url.queryItems?.append(URLQueryItem(name: "pageToken", value: cursor))
            url.percentEncodedQuery = url.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let endpoint = url.url, endpoint.scheme == "https", endpoint.host == "monitoring.googleapis.com" else {
            throw APIProblem(message: "Google 监测地址无效")
        }
        var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private func fetch(_ request: URLRequest) async throws -> Page? {
        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: NoRedirect())
        } catch {
            if Task.isCancelled { throw CancellationError() }
            if (error as? URLError)?.code == .timedOut { throw APIProblem(message: "Google 监测请求超时") }
            throw APIProblem(message: "无法连接 Google 监测服务")
        }
        guard let http = response as? HTTPURLResponse, http.url == request.url else {
            throw APIProblem(message: "Google 监测响应无效")
        }
        switch http.statusCode {
        case 200: break
        case 300...399: throw APIProblem(message: "已拒绝 Google 监测重定向")
        case 401: throw APIProblem(message: "Google 监测未接受本次访问令牌，将自动重试授权")
        case 403:
            struct Failure: Decodable {
                struct Detail: Decodable { let status: String }
                let error: Detail
            }
            let status = data.count <= 65_536 ? (try? JSONDecoder().decode(Failure.self, from: data))?.error.status : nil
            throw APIProblem(message: "请检查 Cloud Monitoring API 是否启用及项目监测读取权限",
                             googleBlock: status == "PERMISSION_DENIED" ? .permission : nil)
        case 404: return nil
        case 429: throw APIProblem(message: "Google 监测请求受限，请稍后重试")
        default: throw APIProblem(message: "Google 监测暂不可用（\(http.statusCode)）")
        }
        guard data.count <= 16 * 1024 * 1024,
              let page = try? JSONDecoder().decode(Page.self, from: data), page.error == nil else {
            throw APIProblem(message: "Google 监测响应格式无效")
        }
        guard page.executionErrors?.isEmpty != false else {
            throw APIProblem(message: "Google 监测返回不完整，未更新趋势")
        }
        return page
    }

    private struct Page: Decodable {
        struct Issue: Decodable {}
        let timeSeries: [Series]?
        let nextPageToken: String?
        let executionErrors: [Issue]?
        let error: Issue?
    }

    private struct SeriesKey: Hashable {
        let hour: Date
        let resource: [String: String]
        let labels: [String: String]
    }

    private struct MeterKey: Hashable {
        let end: Date
        let model: String
        let kind: String
        let modality: String
    }

    private struct Deltas {
        var total: Int64 = 0
        var points = [Date: Int64]()

        mutating func record(end: Date, value: Int64) throws {
            if let previous = points[end] {
                guard previous == value else { throw APIProblem(message: "Google 同一时段的计数冲突，请重新同步") }
                return
            }
            try GoogleMonitoring.add(value, to: &total)
            points[end] = value
        }
    }

    private struct Series: Decodable {
        struct Entity: Decodable { let type: String; let labels: [String: String]? }
        struct Point: Decodable {
            struct Interval: Decodable { let endTime: String }
            struct Value: Decodable { let int64Value: String }
            let interval: Interval
            let value: Value
        }
        let metric: Entity
        let resource: Entity
        let metricKind: String
        let valueType: String
        let points: [Point]

        func add(to counts: inout [SeriesKey: [String: Deltas]], metric expected: String, project: String,
                 alternateID: inout String?, start: Date, end: Date) throws {
            guard metric.type == expected, metricKind == "DELTA", valueType == "INT64",
                  resource.type == GoogleMonitoring.prefix + "Location", var resourceLabels = resource.labels else {
                throw APIProblem(message: "Google 监测项目或指标不匹配")
            }
            // Location series can identify the owner using project_id or
            // resource_container. Check each supplied label and exclude both
            // from grouping so aliases never split one set of quota limits.
            let owners = [resourceLabels.removeValue(forKey: "project_id"),
                          resourceLabels.removeValue(forKey: "resource_container")].compactMap { $0 }
            guard !owners.isEmpty else { throw APIProblem(message: "Google 监测缺少项目标识") }
            for owner in owners {
                let source = owner.hasPrefix("projects/") ? String(owner.dropFirst(9)) : owner
                if source == project { continue }
                guard GoogleMonitoring.validProject(source), (Int64(project) == nil) != (Int64(source) == nil),
                      alternateID == nil || alternateID == source else {
                    throw APIProblem(message: "Google 监测项目不匹配")
                }
                alternateID = source
            }
            var labels = metric.labels ?? [:]
            let limit = labels.removeValue(forKey: "limit_name") ?? ""
            let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            for point in points {
                let timestamp = point.interval.endTime
                guard let time = try? Date(timestamp, strategy: timestamp.contains(".") ? fractional : .iso8601),
                      let count = Int64(point.value.int64Value), count >= 0 else {
                    throw APIProblem(message: "Google 监测数据字段无效")
                }
                // Monitoring reads (start, end]. A delta ending at 00:00
                // belongs to the previous hour and the previous UTC day.
                guard time > start, time <= end else { continue }
                let hour = Date(timeIntervalSince1970: (ceil(time.timeIntervalSince1970 / 3600) - 1) * 3600)
                let key = SeriesKey(hour: hour, resource: resourceLabels, labels: labels)
                try counts[key, default: [:]][limit, default: Deltas()].record(end: time, value: count)
            }
        }
    }
}
