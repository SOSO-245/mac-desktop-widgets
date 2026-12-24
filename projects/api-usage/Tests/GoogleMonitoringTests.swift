import Foundation

private final class MonitoringMock: URLProtocol {
    static var replies: [(Int, String)] = []
    static var requests: [URLRequest] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let (status, body) = Self.replies.removeFirst()
        if status == 0 {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct GoogleMonitoringTests {
    static func main() async throws {
        var checks = 0
        func check(_ condition: Bool, _ name: String) { precondition(condition, name); checks += 1 }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MonitoringMock.self]
        let client = GoogleMonitoring(session: URLSession(configuration: config))
        let project = "test-project", token = "isolated-token", number = "123456789012"
        let now = try Date("2026-12-16T12:15:00Z", strategy: .iso8601)
        let prefix = "generativelanguage.googleapis.com/"
        let output = prefix + "generate_content_usage_output_token_count"
        let paid = prefix + "quota/generate_content_paid_tier_input_token_count/usage"
        let second = prefix + "quota/generate_content_paid_tier_2_input_token_count/usage"
        let third = prefix + "quota/generate_content_paid_tier_3_input_token_count/usage"
        let free = prefix + "quota/generate_content_free_tier_input_token_count/usage"
        let edge = "2026-12-16T00:00:00Z", recent = "2026-12-16T12:14:30.123456789Z"
        let empty = (200, "{}")
        func series(_ type: String, _ points: [(String, String)], limit: String = "", model: String = "test",
                    container: String = "projects/test-project", extra: [String: String] = [:],
                    owner: [String: String]? = nil) -> [String: Any] {
            var labels = ["model": model]
            var resource = owner ?? ["resource_container": container]
            resource["location"] = "global"
            if !limit.isEmpty { labels["limit_name"] = limit }
            labels.merge(extra) { _, new in new }
            return [
                "metric": ["type": type, "labels": labels] as [String: Any],
                "resource": ["type": prefix + "Location", "labels": resource] as [String: Any],
                "metricKind": "DELTA", "valueType": "INT64",
                "points": points.map { ["interval": ["endTime": $0.0], "value": ["int64Value": $0.1]] }
            ]
        }
        func page(_ series: [[String: Any]], next: String = "") -> (Int, String) {
            let data = try! JSONSerialization.data(withJSONObject: ["timeSeries": series, "nextPageToken": next])
            return (200, String(decoding: data, as: UTF8.self))
        }
        func query(_ request: URLRequest, _ name: String) -> String? {
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
        }
        func run(_ replies: [(Int, String)], id: String = "test-project", key: String = "isolated-token",
                 since: Date? = nil) async throws -> GoogleTrend {
            MonitoringMock.requests = []
            MonitoringMock.replies = replies
            return try await client.usage(project: id, accessToken: key, now: now, since: since)
        }
        func failure(_ replies: [(Int, String)], _ message: String, id: String = "test-project", key: String = "isolated-token") async {
            do { _ = try await run(replies, id: id, key: key); fatalError("应拒绝无效数据") }
            catch let error as APIProblem {
                check(error.message.contains(message) && !error.message.contains(token), "错误分类及脱敏 " + message)
            } catch { fatalError("应使用 APIProblem") }
        }

        for value in [project, "a12345", "a" + String(repeating: "z", count: 29), number] {
            check(GoogleMonitoring.validProject(value), "合法项目")
        }
        for value in ["", "short", "0", "01", "TEST-ID", "abcde-", "a_bcde", "abc123\n", "../abcde", "a" + String(repeating: "b", count: 30)] {
            check(!GoogleMonitoring.validProject(value), "非法项目")
        }
        await failure([], "项目", id: "abc/def")
        await failure([], "授权", key: "bad\r\nCookie: value")
        check(MonitoringMock.requests.isEmpty, "非法参数不联网")

        let result = try await run([
            page([series(output, [(recent, "5"), (edge, "8"), ("2026-12-10T00:00:00Z", "999")])], next: "p+1=/&"),
            page([series(output, [("2026-12-10T00:00:01Z", "1"), ("2026-12-15T13:00:00Z", "2"),
                                 ("2026-12-16T12:15:01Z", "999")])]),
            page([series(paid, [(edge, "20"), ("2026-12-15T23:59:00.010Z", "30")], limit: "minute"),
                  series(paid, [(edge, "50")], limit: "day"),
                  series(paid, [(edge, "10")], limit: "day", model: "other")]),
            page([series(second, [(recent, "4")])]), page([series(third, [(recent, "6")])]),
            page([series(free, [("2026-12-15T13:00:00.001Z", "0")])])
        ])
        check(result.hourly.map(\.tokens) == [0, 68, 15], "小时边界、窗口、配额去重、零值")
        check(result.hourly.map { $0.date.ISO8601Format() } == ["2026-12-15T13:00:00Z", "2026-12-15T23:00:00Z", "2026-12-16T12:00:00Z"], "按 UTC 小时对齐")
        check(result.weekly.map(\.tokens) == [1, 70, 15], "7 天不补空桶")
        check(result.weekly.map { $0.date.ISO8601Format() } == ["2026-12-10T00:00:00Z", "2026-12-15T00:00:00Z", "2026-12-16T00:00:00Z"], "UTC 零点归属前一天")
        check(result.note?.contains("部分小时") == true, "未配对的输入输出提示")
        let requests = MonitoringMock.requests
        check(requests.count == 6, "五个指标共用同一时间窗口，仅额外拉取一页")
        check(requests.allSatisfy { $0.httpMethod == "GET" && $0.url?.scheme == "https" && $0.url?.host == "monitoring.googleapis.com"
                && $0.url?.path == "/v3/projects/test-project/timeSeries" && $0.httpBody == nil }, "仅官方只读端点")
        check(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer " + token && !$0.url!.absoluteString.contains(token) }, "令牌仅在授权头")
        check(requests.allSatisfy { query($0, "interval.startTime") == "2026-12-10T00:00:00Z" && query($0, "interval.endTime") == "2026-12-16T12:15:00Z"
                && query($0, "view") == "FULL" }, "查询含今天的 UTC 7 日")
        check(requests.compactMap { query($0, "filter") } == [output, output, paid, second, third, free].map { "project = \"test-project\" AND metric.type = \"\($0)\"" }, "限定项目和指标")
        check(query(requests[1], "pageToken") == "p+1=/&" && requests[1].url!.absoluteString.contains("%2B"), "分页转义")
        let encoded = try JSONEncoder().encode(result)
        let decoded = try JSONDecoder().decode(GoogleTrend.self, from: encoded)
        check(decoded.hourly == result.hourly && decoded.weekly == result.weekly && decoded.note == result.note, "缓存往返")
        check(decoded.metering == result.metering && decoded.meteringStart == result.meteringStart, "计量缓存往返")
        let legacy = try JSONDecoder().decode(GoogleTrend.self, from: Data(#"{"hourly":[],"weekly":[]}"#.utf8))
        check(legacy.metering == nil && legacy.meteringStart == nil, "旧版无计量数据的缓存仍可读取")
        let recentEnd = try Date(recent, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
        let raw = result.metering ?? []
        check(raw.contains(GoogleMeterPoint(end: recentEnd, model: "test", kind: "paid", tokens: 10, modality: "")),
              "同模型同终点可合并不同付费档位，保留亚秒终点")
        check(raw.contains { $0.kind == "free" && $0.tokens == 0 }, "免费档真实零值可区分缺测")
        check(raw.filter { $0.kind == "paid" && $0.model == "other" }.map(\.tokens) == [10], "同终点不同模型保留")
        check(raw.filter { $0.kind == "paid" && $0.model == "test" }.map(\.tokens) == [30, 20, 10],
              "同小时同额的多条配额只保留最细一组，不叠加")

        let oldStart = try Date("2026-11-28T12:05:00Z", strategy: .iso8601)
        let oldEnd = oldStart.addingTimeInterval(60)
        let repeated = series(output, [(recent, "6")], extra: ["output_modality":"TEXT", "thinking_enabled":"false"])
        let replay = [
            page([repeated], next: "next"),
            page([repeated,
                  series(output, [(recent, "3")], extra: ["output_modality":"TEXT", "thinking_enabled":"true"]),
                  series(output, [(recent, "5")], extra: ["output_modality":"AUDIO"])]),
            page([series(paid, [(oldStart.ISO8601Format(),"100"), (oldEnd.ISO8601Format(),"12"), (recent,"7")],
                         extra: ["input_modality":"TEXT"])]),
            empty, empty, page([series(free, [(recent,"45")])])
        ]
        let extended = try await run(replay, since: oldStart)
        check(extended.meteringStart == oldStart && MonitoringMock.requests.allSatisfy {
            query($0,"interval.startTime") == oldStart.ISO8601Format()
        }, "计量窗口可早于七天并覆盖分页")
        let samples = extended.metering ?? []
        check(samples.first == GoogleMeterPoint(end: oldEnd, model: "test", kind: "paid", tokens: 12, modality: "TEXT"),
              "校准瞬间终点不重复收费，其后第一个计量点保留")
        check(extended.weekly.map(\.tokens) == [66] && extended.hourly.map(\.tokens) == [66], "旧计量样本不进入七天和小时图表")
        check(samples.filter { $0.kind == "output" && $0.modality == "TEXT" }.map(\.tokens) == [9],
              "重复页只算一次，独立输出维度仍应计入")
        check(samples.filter { $0.kind == "output" && $0.modality == "AUDIO" }.map(\.tokens) == [5], "跨模态输出不混合")
        check(samples.filter { $0.kind == "free" }.map(\.tokens) == [45], "相同模型与时间的免费和付费输入不混合")
        let again = try await run(replay, since: oldStart)
        check(again.metering == samples, "重复轮询的样本顺序稳定")
        let bounded = try await run(Array(repeating: empty, count: 5), since: .distantPast)
        check(bounded.meteringStart == now.addingTimeInterval(-30 * 86400) && bounded.metering?.isEmpty == true,
              "最远只查三十天，缺测不补零")
        let short = try await run(Array(repeating: empty, count: 5), since: now.addingTimeInterval(-60))
        check(short.meteringStart == result.meteringStart, "近期校准不缩短图表窗口")
        await failure([page([series(output, [(recent,"5")])], next: "next"),
                       page([series(output, [(recent,"8")])])], "计数冲突")
        await failure([page([series(output, [(recent,"2")], model: String(repeating:"m", count:257))])], "模型")

        let both = try await run([page([series(output, [(recent, "3")])]), page([series(paid, [(recent, "7")])]), empty, empty, empty], id: number)
        check(both.note == nil && both.hourly.first?.tokens == 10, "同小时输入加输出")
        check(query(MonitoringMock.requests.first!, "filter")?.contains("project = " + number + " AND") == true, "项目号过滤")
        let aliases = try await run([
            page([series(output, [(recent, "3")], container: "projects/" + number)]),
            page([series(paid, [(recent, "7")], limit: "minute", container: number),
                  series(paid, [(recent, "7")], limit: "day", container: project)]), empty, empty, empty
        ])
        check(aliases.hourly.first?.tokens == 10, "项目名及项目号不同表示不重复统计")
        let owner = ["project_id": project]
        let imageModel = "gemini-nano-banana-3"
        let mixedNames = ["project_id": project, "resource_container": "projects/" + number]
        let imageResults = try await run([
            page([series(output, [(recent, "1600")], model: imageModel,
                         extra: ["output_modality":"image","thinking_enabled":"true"], owner: owner),
                  series(output, [(recent, "300")], model: imageModel,
                         extra: ["output_modality":"text","thinking_enabled":"true"], owner: owner)]),
            page([series(paid, [("2026-12-16T12:13:13Z","25"),(recent,"2")], limit:"minute",
                         model:imageModel, extra:["method":"GenerateContent"], owner:owner),
                  series(paid, [("2026-12-16T12:13:56Z","27")], limit:"perUser",
                         model:imageModel, extra:["method":"GenerateContent"], owner:mixedNames)]),
            empty, empty, empty
        ])
        check(imageResults.note == nil && imageResults.hourly.map(\.tokens) == [1927], "支持 project_id 并合并两种标签下的配额")
        check(imageResults.metering?.filter { $0.kind == "paid" }.map(\.tokens) == [25,2], "多档限制只取一次输入")
        check(imageResults.metering?.filter { $0.modality == "image" }.map(\.tokens) == [1600], "保留图像输出")
        check(imageResults.metering?.filter { $0.modality == "text" }.map(\.tokens) == [300], "保留文本输出")
        let idByNumber = try await run([page([series(output, [(recent,"9")], owner:owner)]), empty,empty,empty,empty],id:number)
        check(idByNumber.hourly.first?.tokens == 9, "项目号查询兼容 project_id")
        for invalid in [[:], ["project_id":""], ["project_id":"other-project"],
                        ["project_id":project,"resource_container":"projects/other-project"],
                        ["project_id":"other-project","resource_container":project],
                        ["project_id":number,"resource_container":"projects/67890"]] {
            await failure([page([series(output, [(recent,"2")], owner:invalid)])], "项目")
        }
        let none = try await run(Array(repeating: empty, count: 5))
        check(none.note != nil && none.hourly.isEmpty && none.weekly.isEmpty, "无数据保留未知")
        let onlyOut = try await run([page([series(output, [(recent, "2")])]), (404, "{}"), empty, empty, empty])
        check(onlyOut.note?.contains("仅显示输出") == true && onlyOut.note?.contains("不可用") == true, "缺失输入")
        let onlyIn = try await run([empty, page([series(paid, [(recent, "20")], limit: "day"), series(paid, [(recent, "5")], limit: "minute")]), empty, empty, empty])
        check(onlyIn.hourly.first?.tokens == 20 && onlyIn.note?.contains("最大值") == true && onlyIn.note?.contains("仅显示输入") == true, "配额不一致时不叠加")
        for status in ["PERMISSION_DENIED", "RESOURCE_EXHAUSTED"] {
            do {
                _ = try await run([(403, #"{"error":{"status":"\#(status)"}}"#)])
                fatalError("403 accepted")
            } catch let error as APIProblem {
                check(error.googleBlock == (status == "PERMISSION_DENIED" ? .permission : nil), "403 " + status)
            }
        }
        for (code, message) in [(401, "授权"), (403, "权限"), (429, "受限"), (302, "重定向"), (503, "暂不可用"), (0, "超时")] {
            await failure([(code, token)], message)
        }
        await failure(Array(repeating: (404, "{}"), count: 5), "未找到")
        await failure([page([], next: "p2"), (404, "{}")], "分页")
        await failure([page([series(paid, [(recent, "1")])])], "指标")
        await failure([page([], next: "loop"), page([], next: "loop")], "分页")
        await failure([(200, #"{"executionErrors":[{"message":"isolated-token"}]}"#)], "不完整")
        await failure([(200, "invalid")], "格式")
        await failure([page([series(output, [(recent, "-1")])])], "字段")
        await failure([page([series(output, [("invalid", "2")])])], "字段")
        await failure([page([series(output, [(recent, "2")], container: "projects/other-project")])], "项目")
        await failure([page([series(output, [(recent, "2")], container: "projects/12345"), series(output, [(recent, "3")], container: "projects/12346")])], "项目")
        await failure([page([series(output, [(recent, String(Int64.max)), (recent, "1")])])], "计数")
        print("PASS: \(checks) 项 Google 监测隔离检查，未访问真实账号")
    }
}
