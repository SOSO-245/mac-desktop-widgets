import AppKit
import Combine
import Foundation

final class LoopbackSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        // A local status endpoint must never redirect requests off the machine.
        completionHandler(nil)
    }
}

/// Shared by the production reader and regression tests; collection reads only.
enum ClashControllerRead {
    static func request(path: String, secret: String) throws -> URLRequest {
        guard ["configs", "proxies", "connections", "providers/proxies"].contains(path),
              let url = URL(string: "http://127.0.0.1:9090/\(path)") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 4
        return try FlClashAuthorization.apply(to: request, secret: secret)
    }
}

/// `/traffic` reports bytes per second for traffic handled by the Clash core.
/// It is not a subscription billing counter, and may include DIRECT traffic.
struct TrafficSample {
    let uploadBps: Double
    let downloadBps: Double

    static func decode(_ data: Data) -> TrafficSample? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let up = finiteNumber(object["up"]),
              let down = finiteNumber(object["down"]) else { return nil }
        return TrafficSample(uploadBps: up, downloadBps: down)
    }

    private static func finiteNumber(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue >= 0 else { return nil }
        return number.doubleValue
    }
}

/// The controller includes an unbounded metadata dictionary per connection.
/// Neither rates nor counters need it. Decode just the values used for deltas.
private struct ConnectionFrame: Decodable {
    struct Row: Decodable {
        let id: String
        let upload: Double
        let download: Double
        let chains: [String]
        let start: String?

        enum Keys: String, CodingKey { case id, upload, download, chains, start }

        init(from decoder: Decoder) throws {
            // A non-object makes the whole frame invalid. A malformed field in
            // an object invalidates proxy rates only, not the global counters.
            let values = try decoder.container(keyedBy: Keys.self)
            id = (try? values.decode(String.self, forKey: .id)) ?? ""
            upload = (try? values.decode(Double.self, forKey: .upload)) ?? -1
            download = (try? values.decode(Double.self, forKey: .download)) ?? -1
            chains = (try? values.decode([String].self, forKey: .chains)) ?? []
            start = try? values.decodeIfPresent(String.self, forKey: .start)
        }
    }

    private enum Keys: String, CodingKey { case connections, uploadTotal, downloadTotal }
    let uploadTotal: Double?
    let downloadTotal: Double?
    let count: Int
    let rows: [Row]?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        uploadTotal = try? root.decodeIfPresent(Double.self, forKey: .uploadTotal)
        downloadTotal = try? root.decodeIfPresent(Double.self, forKey: .downloadTotal)
        // Mihomo emits null for idle streams. A missing field is not idle.
        if try root.decodeNil(forKey: .connections) {
            rows = []
            count = 0
            return
        }
        var list = try root.nestedUnkeyedContainer(forKey: .connections)
        if let size = list.count, size > 100_000 {
            // Preserve counts and totals but never build an oversized baseline.
            count = try Self.countObjects(&list)
            rows = nil
            return
        }
        var decoded = [Row]()
        decoded.reserveCapacity(list.count ?? 0)
        while !list.isAtEnd {
            decoded.append(try list.decode(Row.self))
        }
        count = decoded.count
        rows = decoded
    }

    private static func countObjects(_ list: inout UnkeyedDecodingContainer) throws -> Int {
        while !list.isAtEnd { _ = try list.nestedContainer(keyedBy: Row.Keys.self) }
        return list.currentIndex
    }

    /// Standard mode also polls HTTP. Validate object shape without decoding
    /// any individual fields. HTTP null means no usable count, unlike WebSocket.
    struct CountOnly: Decodable {
        let count: Int
        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: Keys.self)
            var list = try root.nestedUnkeyedContainer(forKey: .connections)
            count = try ConnectionFrame.countObjects(&list)
        }
    }
}

extension ConnectionMetrics {
    static func countResponse(_ data: Data?) -> Int? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ConnectionFrame.CountOnly.self, from: data).count
    }
}

/// Difference each live connection, never difference the sum of a changing list.
/// Short-lived connections between snapshots cannot be observed by this API.
struct ProxyTrafficSampler {
    private struct Counter {
        let up: Double
        let down: Double
        let chains: [String]
    }
    // Immutable format styles safely share their configuration across frames.
    // Mihomo can send RFC 3339 with or without a fractional part.
    private static let seconds = Date.ISO8601FormatStyle()
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private static func parseDate(_ value: String) -> Date? {
        try? (value.contains(".") ? fractional : seconds).parse(value)
    }

    private var previous: [String: Counter] = [:]
    private var previousTime: TimeInterval?
    private var previousDate: Date?

    mutating func sample(_ data: Data, proxyTypes: [String: String],
                         time: TimeInterval = ProcessInfo.processInfo.systemUptime,
                         date: Date = Date()) -> TrafficSample? {
        guard let frame = try? JSONDecoder().decode(ConnectionFrame.self, from: data)
        else { self = Self(); return nil }
        return sample(frame.rows, proxyTypes: proxyTypes, time: time, date: date)
    }

    fileprivate mutating func sample(_ rows: [ConnectionFrame.Row]?, proxyTypes: [String: String],
                                     time: TimeInterval, date: Date, maximumGap: TimeInterval = 5) -> TrafficSample? {
        guard let rows, rows.count <= 100_000 else { self = Self(); return nil }
        var current: [String: Counter] = [:]
        current.reserveCapacity(rows.count)
        let elapsed = time - (previousTime ?? time)
        let comparable = time.isFinite && elapsed > 0 && elapsed <= maximumGap
        var up = 0.0, down = 0.0
        var reset = false
        for row in rows {
            let id = row.id
            guard !id.isEmpty, !row.chains.isEmpty,
                  row.upload.isFinite, row.upload >= 0, row.download.isFinite, row.download >= 0,
                  current.updateValue(Counter(up: row.upload, down: row.download, chains: row.chains), forKey: id) == nil
            else { self = Self(); return nil }
            guard comparable, !reset, Self.isProxy(row.chains, types: proxyTypes) else { continue }
            if let old = previous[id] {
                guard row.chains == old.chains else { continue }
                if row.upload < old.up || row.download < old.down {
                    // Keep building the full new baseline after a counter reset.
                    reset = true
                    continue
                }
                up += row.upload - old.up
                down += row.download - old.down
            } else if let oldDate = previousDate, let value = row.start,
                      let start = Self.parseDate(value), start >= oldDate, start <= date {
                up += row.upload
                down += row.download
            }
        }
        previous = current
        previousTime = time
        previousDate = date
        guard comparable, !reset, up.isFinite, down.isFinite else { return nil }
        let rate = TrafficSample(uploadBps: up / elapsed, downloadBps: down / elapsed)
        return rate.uploadBps.isFinite && rate.downloadBps.isFinite ? rate : nil
    }

    static func isProxy(_ chains: [String], types: [String: String]) -> Bool {
        // Mihomo lists the actual outbound first, followed by policy groups.
        guard let leaf = chains.first, !leaf.isEmpty else { return false }
        let excluded = ["direct", "reject", "reject-drop", "compatible", "pass"]
        return !excluded.contains(leaf.lowercased()) && !excluded.contains((types[leaf] ?? "").lowercased())
    }
}

/// Resolve the selected group to the current leaf from the *running* core.
/// Saved selections alone cannot identify the current node of a URLTest group.
struct ProxySelection {
    let nodeName: String?
    let groupName: String?
    let latencyMS: Int?

    static func resolve(proxies: [String: Any], mode: String?, currentGroup: String?,
                        selected: [String: String] = [:]) -> ProxySelection? {
        guard let mode, ["direct", "global", "rule"].contains(mode.lowercased()) else { return nil }
        if mode.lowercased() == "direct" {
            return ProxySelection(nodeName: "DIRECT", groupName: "直连模式", latencyMS: nil)
        }
        let entries = proxies.compactMapValues { $0 as? [String: Any] }
        let root: String
        if mode.lowercased() == "global" {
            guard entries["GLOBAL"] != nil else { return nil }
            root = "GLOBAL"
        } else if let currentGroup, let group = entries[currentGroup],
                  currentGroup != "GLOBAL", isGroup(group) {
            root = currentGroup
        } else {
            // In rule mode several policy groups may be active simultaneously.
            // Only infer a group when its role is unambiguous; do not pretend
            // an arbitrary first proxy is the user's current node.
            let groups = entries.filter { $0.key != "GLOBAL" && isGroup($0.value) }
            let savedGroups = groups.filter { selected[$0.key] != nil }
            let candidates = savedGroups.isEmpty ? groups : savedGroups
            let ranked = candidates.map { (name: $0.key, rank: primaryGroupRank($0.key)) }
            let bestRank = ranked.map(\.rank).max() ?? 0
            let best = ranked.filter { $0.rank == bestRank && bestRank > 0 }
            if best.count == 1 {
                root = best[0].name
            } else if groups.count == 1, let only = groups.keys.first {
                root = only
            } else {
                return ProxySelection(nodeName: nil, groupName: "多个策略组", latencyMS: nil)
            }
        }

        var name = root
        var visited = Set<String>()
        for _ in 0..<32 {
            guard visited.insert(name).inserted, let proxy = entries[name] else {
                return ProxySelection(nodeName: nil, groupName: root, latencyMS: nil)
            }
            if let next = proxy["now"] as? String, !next.isEmpty {
                name = next
                continue
            }
            if isGroup(proxy) {
                // LoadBalance groups do not have a single selected leaf.
                return ProxySelection(nodeName: nil, groupName: root, latencyMS: nil)
            }
            return ProxySelection(nodeName: name, groupName: root, latencyMS: latestLatency(proxy))
        }
        return ProxySelection(nodeName: nil, groupName: root, latencyMS: nil)
    }

    /// Supplement only unique provider leaves; never replace a running core entry.
    static func catalog(proxies:[String:Any],providers:[String:[String:Any]]) -> (entries:[String:Any],providersByNode:[String:String]) {
        var entries=proxies;var candidates:[String:[(String,[String:Any])]]=[:]
        for (provider,data) in providers {
            for node in data["proxies"] as? [[String:Any]] ?? [] {
                guard let name=node["name"] as? String,!name.isEmpty,proxies[name]==nil else{continue}
                candidates[name,default:[]].append((provider,node))
            }
        }
        var source:[String:String]=[:]
        for (name,matches) in candidates where matches.count==1 {
            entries[name]=matches[0].1;source[name]=matches[0].0
        }
        return (entries,source)
    }

    private static func isGroup(_ value: [String: Any]) -> Bool {
        let type = (value["type"] as? String ?? "").lowercased()
        return ["selector", "urltest", "fallback", "loadbalance", "relay"].contains(type)
            || value["all"] is [String]
    }

    private static func primaryGroupRank(_ name: String) -> Int {
        let lower = name.lowercased()
        if lower.contains("手动") || lower.contains("manual") { return 3 }
        if lower.contains("节点选择") || lower.contains("代理选择") || lower == "proxy" || lower == "proxies" { return 2 }
        if lower.contains("自动选择") || lower.contains("自动切换") { return 1 }
        return 0
    }

    private static func latestLatency(_ proxy: [String: Any]) -> Int? {
        guard let history = proxy["history"] as? [[String: Any]], let last = history.last,
              let value = last["delay"] as? NSNumber,
              CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite, value.intValue > 0, value.intValue <= 65535 else { return nil }
        return value.intValue
    }
}

/// Build one leaf-node delay request. This endpoint never changes a selection.
struct ClashLatencyProbe {
    static let fallbackURL = "https://www.gstatic.com/generate_204"

    static func testURL(configuration: [String: Any]) -> String {
        for key in ["test-url", "testUrl", "url-test-url", "url-test"] {
            guard let value = configuration[key] as? String,
                  let components = URLComponents(string: value),
                  ["http", "https"].contains(components.scheme?.lowercased() ?? ""),
                  let host = components.host, !host.isEmpty,
                  components.user == nil, components.password == nil else { continue }
            return value
        }
        return fallbackURL
    }

    static func request(nodeName: String, testURL: String, provider:String?=nil) throws -> URLRequest {
        // Encode the entire name as exactly one path segment, including slashes,
        // percent signs, dots, Unicode, and query/fragment delimiters.
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_~")
        guard !nodeName.isEmpty, let encoded = nodeName.addingPercentEncoding(withAllowedCharacters: allowed) else {
            throw URLError(.badURL)
        }
        var components = URLComponents()
        components.scheme = "http"
        components.host = "127.0.0.1"
        components.port = 9090
        if let provider {
            guard !provider.isEmpty,let encodedProvider=provider.addingPercentEncoding(withAllowedCharacters:allowed) else{throw URLError(.badURL)}
            components.percentEncodedPath="/providers/proxies/\(encodedProvider)/\(encoded)/healthcheck"
        } else {components.percentEncodedPath="/proxies/\(encoded)/delay"}
        components.queryItems = [URLQueryItem(name: "timeout", value: "5000"),
                                 URLQueryItem(name: "url", value: testURL)]
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        // Allow the core's five-second probe deadline to return its own result.
        request.timeoutInterval = 7
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    static func decode(data: Data, response: URLResponse) throws -> Int {
        guard let http = response as? HTTPURLResponse,
              response.url?.scheme == "http", response.url?.host == "127.0.0.1",
              response.url?.port == 9090 else { throw URLError(.badServerResponse) }
        if [408, 504].contains(http.statusCode) { throw URLError(.timedOut) }
        guard http.statusCode == 200, data.count <= 65_536,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let delay = json["delay"] as? NSNumber,
              CFGetTypeID(delay) != CFBooleanGetTypeID(),
              delay.doubleValue.isFinite, delay.doubleValue >= 1, delay.doubleValue <= 65535,
              delay.doubleValue.rounded(.towardZero) == delay.doubleValue else {
            throw URLError(.badServerResponse)
        }
        return delay.intValue
    }
}

@MainActor
final class FlClashMonitor: ObservableObject {
    @Published var snapshot = MonitorSnapshot()

    private var trafficScope = TrafficScope.load()
    private var proxySampler = DualTrafficSampler()
    private var proxyTypes: [String: String] = [:]
    private var providersByNode:[String:String]=[:]
    private var latencyProvider:String?

    func setTrafficScope(_ value: TrafficScope) {
        guard value != trafficScope else { return }
        trafficScope=value
        UserDefaults.standard.set(value.rawValue,forKey:"flclashTrafficScope")
        snapshot.trafficScope=value
        snapshot.selectTrafficComparison()
    }

    private var pollingTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var refreshID: UUID?
    private var trafficTask: Task<Void, Never>?
    private var webSocket: URLSessionWebSocketTask?
    private var generation = 0
    private var activeSubscription: ActiveSubscription?
    private var controllerEnabled = false
    private var controllerSecret = ""
    private var lightweight = false
    private var resting = false

    #if UNIFIED_DESK
    func setActivity(lightweight: Bool, resting: Bool) {
        let modeChanged = self.lightweight != lightweight
        guard modeChanged || self.resting != resting else { return }
        self.lightweight = lightweight
        self.resting = resting
        guard running else { return }
        if resting || modeChanged {
            let connected = snapshot.isConnected
            disconnectTraffic()
            if resting { cancelAutomaticLatency() }
            clearSpeeds()
            snapshot.isConnected = connected
            snapshot.connectionCount = nil
        }
        if !resting { refresh() }
    }
    #endif
    private var controllerIssue: String?
    private var lastTrafficAt: Date?
    private var socketStartedAt: Date?
    private var running = false
    private var preferenceError = false
    private var latencyTask: Task<Void, Never>?
    private var latencyRequestID: UUID?
    private var latencyNodeName: String?
    private var latencyTestURL: String?
    private var lastLatencyAttemptAt: ContinuousClock.Instant?

    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 4
        config.timeoutIntervalForResource = 3600
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        // Local status requests must never travel through a configured proxy.
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: LoopbackSessionDelegate(), delegateQueue: nil)
    }()

    func start() {
        guard !running else { return }
        running = true
        snapshot.trafficScope = trafficScope
        generation += 1
        pollingTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                guard let self else { return }
                let interval = self.resting ? 60 : (self.lightweight ? (self.snapshot.isConnected ? 12 : 30) : 2)
                if tick % interval == 0 { self.refresh() }
                self.expireTrafficIfNeeded()
                tick += 1
                do { try await Task.sleep(nanoseconds: 1_000_000_000) }
                catch { return }
            }
        }
    }

    func stop() {
        running = false
        generation += 1
        pollingTask?.cancel()
        pollingTask = nil
        refreshTask?.cancel()
        refreshTask = nil
        refreshID = nil
        disconnectTraffic()
        clearLiveValues()
        snapshot.connectionState = "监测已暂停"
    }

    func refresh() {
        readPreferences()
        snapshot.isRunning = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == "com.follow.clash"
                || $0.executableURL?.path == "/Applications/FlClash.app/Contents/MacOS/FlClash"
        }
        guard running, snapshot.isRunning, controllerEnabled else {
            refreshTask?.cancel()
            refreshTask = nil
            refreshID = nil
            disconnectTraffic()
            clearLiveValues()
            updateConnectionState()
            return
        }
        if !resting && trafficTask == nil { startTraffic() }
        guard refreshTask == nil else { return }
        let currentGeneration = generation
        let profileID = activeSubscription?.id
        let requestID = UUID()
        refreshID = requestID
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.refreshID == requestID {
                    self.refreshTask = nil
                    self.refreshID = nil
                }
            }
            do {
                let config = try await self.readEndpoint("configs")
                let catalog = try await self.readProxyCatalog()
                self.providersByNode=catalog.providersByNode
                let response:[String:Any]=["proxies":catalog.entries]
                guard !Task.isCancelled, self.generation == currentGeneration,
                      self.activeSubscription?.id == profileID else { return }
                self.proxyTypes = (response["proxies"] as? [String: [String: Any]] ?? [:]).compactMapValues { $0["type"] as? String }
                let selection = ProxySelection.resolve(
                    proxies: response["proxies"] as? [String: Any] ?? [:],
                    mode: config["mode"] as? String,
                    currentGroup: self.activeSubscription?.currentGroup,
                    selected: self.activeSubscription?.selected ?? [:]
                )
                self.snapshot.nodeName = selection?.nodeName
                self.snapshot.groupName = selection?.groupName
                self.controllerIssue = nil
                // The two-second status poll must not overwrite a fresh probe
                // (or a timeout) with the core's older history entry.
                if self.resting {
                    self.snapshot.isConnected = true
                } else {
                    self.updateAutomaticLatency(selection: selection, configuration: config)
                }
                if !self.lightweight {
                    let connections = try? await self.readEndpointData("connections")
                    guard !Task.isCancelled, self.generation == currentGeneration, self.activeSubscription?.id == profileID else { return }
                    self.snapshot.connectionCount = ConnectionMetrics.countResponse(connections)
                }
                self.updateConnectionState()
            } catch {
                guard !Task.isCancelled, self.generation == currentGeneration else { return }
                self.snapshot.connectionCount = nil
                if self.resting { self.snapshot.isConnected = false }
                self.snapshot.nodeName = nil
                self.snapshot.groupName = nil
                self.controllerIssue = (error as? URLError)?.code == .userAuthenticationRequired
                    ? "本机接口认证失败" : "本机接口暂不可用"
                self.cancelAutomaticLatency()
                self.updateConnectionState()
            }
        }
    }

    private func readPreferences() {
        do {
            let config = try FlClashPreferences.read()
            preferenceError = false
            snapshot.metadataIssue = nil
            let subscription = ActiveSubscription.decode(configuration: config)
            if activeSubscription?.id != subscription?.id {
                cancelAutomaticLatency()
                disconnectTraffic()
                clearSpeeds()
                snapshot.nodeName = nil
                snapshot.groupName = nil
                snapshot.latencyMS = nil
                snapshot.trafficComparison = nil; snapshot.speedHistory = []
                snapshot.uploadSpeedHistory = []
            }
            activeSubscription = subscription
            snapshot.profileName = subscription?.name
            snapshot.usedBytes = subscription?.usedBytes
            snapshot.totalBytes = subscription?.totalBytes
            snapshot.expiresAt = subscription?.expiresAt
            snapshot.subscriptionUpdatedAt = subscription?.updatedAt
            let patch = config["patchClashConfig"] as? [String: Any]
            controllerEnabled = patch?["external-controller"] as? String == "127.0.0.1:9090"
            let secret = patch?["secret"] as? String ?? ""
            if secret != controllerSecret {
                controllerSecret = secret
                generation += 1
                refreshTask?.cancel(); refreshTask = nil; refreshID = nil
                cancelAutomaticLatency()
                disconnectTraffic()
                clearSpeeds()
                controllerIssue = nil
            }
        } catch {
            preferenceError = true
            snapshot.metadataIssue = "暂时无法读取套餐资料"
            activeSubscription = nil
            controllerEnabled = false
            controllerSecret = ""
            snapshot.profileName = nil
            snapshot.usedBytes = nil
            snapshot.totalBytes = nil
            snapshot.expiresAt = nil
            snapshot.subscriptionUpdatedAt = nil
        }
    }

    private func readEndpointData(_ path: String) async throws -> Data {
        let request = try ClashControllerRead.request(path: path, secret: controllerSecret)
        let (data, response) = try await session.data(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 401 { throw URLError(.userAuthenticationRequired) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.url?.host == "127.0.0.1", response.url?.port == 9090,
              data.count <= 8_000_000 else { throw URLError(.badServerResponse) }
        return data
    }

    private func readEndpoint(_ path: String) async throws -> [String: Any] {
        let data = try await readEndpointData(path)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.badServerResponse)
        }
        return json
    }

    private func readProxyCatalog() async throws -> (entries:[String:Any],providersByNode:[String:String]) {
        let response=try await readEndpoint("proxies")
        let extra=try? await readEndpoint("providers/proxies")
        return ProxySelection.catalog(proxies:response["proxies"] as? [String:Any] ?? [:],providers:extra?["providers"] as? [String:[String:Any]] ?? [:])
    }

    private func updateAutomaticLatency(selection: ProxySelection?, configuration: [String: Any]) {
        guard running, controllerEnabled, snapshot.isRunning,
              let nodeName = selection?.nodeName, !nodeName.isEmpty,
              !["DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE"].contains(nodeName.uppercased()) else {
            cancelAutomaticLatency()
            return
        }
        let testURL = ClashLatencyProbe.testURL(configuration: configuration)
        let provider=providersByNode[nodeName]
        if latencyNodeName != nodeName || latencyTestURL != testURL || latencyProvider != provider {
            cancelAutomaticLatency()
            latencyNodeName = nodeName
            latencyTestURL = testURL
            latencyProvider = provider
        }
        guard latencyTask == nil else { return }
        let now = ContinuousClock.now
        if let lastLatencyAttemptAt, now - lastLatencyAttemptAt < .seconds(30) { return }
        lastLatencyAttemptAt = now
        let currentGeneration = generation
        let profileID = activeSubscription?.id
        let requestID = UUID()
        latencyRequestID = requestID
        // Keep the previous result for this same node until the request completes.
        // Node/route changes still clear it in cancelAutomaticLatency().
        if snapshot.latencyMS == nil { snapshot.latencyKind = "自动测速中" }
        latencyTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.latencyRequestID == requestID {
                    self.latencyTask = nil
                    self.latencyRequestID = nil
                }
            }
            do {
                let request = try FlClashAuthorization.apply(
                    to: ClashLatencyProbe.request(nodeName: nodeName, testURL: testURL,provider:provider), secret: self.controllerSecret)
                let (data, response) = try await self.session.data(for: request)
                let delay = try ClashLatencyProbe.decode(data: data, response: response)
                guard !Task.isCancelled, self.generation == currentGeneration,
                      self.latencyRequestID == requestID, self.latencyNodeName == nodeName,
                      self.activeSubscription?.id == profileID else { return }

                // Re-read the running selection before publishing. A node or
                // profile may have changed while this request was in flight.
                let latestConfig = try await self.readEndpoint("configs")
                let latestCatalog = try await self.readProxyCatalog()
                self.providersByNode=latestCatalog.providersByNode
                let latestProxies:[String:Any]=["proxies":latestCatalog.entries]
                self.readPreferences()
                guard !Task.isCancelled, self.running, self.controllerEnabled, self.snapshot.isRunning,
                      self.generation == currentGeneration,
                      self.latencyRequestID == requestID, self.latencyNodeName == nodeName,
                      self.activeSubscription?.id == profileID else { return }
                let confirmed = ProxySelection.resolve(
                    proxies: latestProxies["proxies"] as? [String: Any] ?? [:],
                    mode: latestConfig["mode"] as? String,
                    currentGroup: self.activeSubscription?.currentGroup,
                    selected: self.activeSubscription?.selected ?? [:]
                )
                guard confirmed?.nodeName == nodeName,self.providersByNode[nodeName]==provider,
                      ClashLatencyProbe.testURL(configuration: latestConfig) == testURL else {
                    self.snapshot.nodeName = confirmed?.nodeName
                    self.snapshot.groupName = confirmed?.groupName
                    self.updateAutomaticLatency(selection: confirmed, configuration: latestConfig)
                    return
                }
                self.snapshot.latencyMS = delay
                self.snapshot.latencyIsLive = true
                self.snapshot.latencyKind = "自动测速"
            } catch {
                guard !Task.isCancelled, self.generation == currentGeneration,
                      self.latencyRequestID == requestID, self.latencyNodeName == nodeName,
                      self.activeSubscription?.id == profileID else { return }
                self.snapshot.latencyMS = nil
                self.snapshot.latencyIsLive = false
                self.snapshot.latencyKind = (error as? URLError)?.code == .timedOut ? "自动测速超时" : "自动测速未成功"
            }
        }
    }

    private func cancelAutomaticLatency() {
        latencyTask?.cancel()
        latencyTask = nil
        latencyRequestID = nil
        latencyNodeName = nil
        latencyTestURL = nil
        latencyProvider = nil
        lastLatencyAttemptAt = nil
        snapshot.latencyMS = nil
        snapshot.latencyIsLive = false
        snapshot.latencyKind = "等待自动测速"
    }

    private func startTraffic() {
        var cadence = TrafficCadence(lightweight: lightweight)
        let path = "connections?interval=\(cadence.intervalMS)"
        guard running, controllerEnabled, snapshot.isRunning, trafficTask == nil,
              let url = URL(string: "ws://127.0.0.1:9090/\(path)") else { return }
        proxySampler = DualTrafficSampler()
        let currentGeneration = generation
        guard let request = try? FlClashAuthorization.apply(to: URLRequest(url: url), secret: controllerSecret) else {
            controllerIssue = "本机接口认证配置无效"
            return
        }
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 8_000_000
        webSocket = socket
        socketStartedAt = Date()
        socket.resume()
        trafficTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.webSocket === socket {
                    self.webSocket = nil
                    self.trafficTask = nil
                    self.socketStartedAt = nil
                }
                socket.cancel(with: .goingAway, reason: nil)
            }
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard !Task.isCancelled, self.generation == currentGeneration,
                          self.webSocket === socket else { return }
                    let time = ProcessInfo.processInfo.systemUptime
                    guard cadence.accepts(time) else { continue }
                    let data: Data
                    switch message {
                    case .data(let bytes): data = bytes
                    case .string(let text): data = Data(text.utf8)
                    @unknown default: continue
                    }
                    guard let pair = self.proxySampler.sample(data, proxyTypes: self.proxyTypes, time: time, maximumGap: cadence.maximumGap) else {
                        self.clearSpeeds();continue
                    }
                    let now = Date()
                    self.lastTrafficAt = now
                    var next = self.snapshot
                    next.sampledAt = now
                    next.recordTrafficComparison(pair)
                    if self.lightweight { next.connectionCount = self.proxySampler.connectionCount }
                    next.isConnected = true
                    next.connectionState = self.connectionState(connected: true)
                    self.snapshot = next
                }
            } catch {
                guard !Task.isCancelled, self.generation == currentGeneration,
                      self.webSocket === socket else { return }
                self.clearSpeeds()
                self.updateConnectionState()
            }
        }
    }

    private func expireTrafficIfNeeded() {
        let reference = lastTrafficAt ?? socketStartedAt
        if let reference, Date().timeIntervalSince(reference) > TrafficCadence(lightweight: lightweight).maximumGap {
            disconnectTraffic()
            clearSpeeds()
            updateConnectionState()
        }
    }

    private func disconnectTraffic() {
        proxySampler = DualTrafficSampler()
        trafficTask?.cancel()
        trafficTask = nil
        webSocket?.cancel(with: .goingAway, reason: nil)
        webSocket = nil
        socketStartedAt = nil
        lastTrafficAt = nil
    }

    private func clearSpeeds() {
        if lightweight { snapshot.connectionCount = nil }
        snapshot.uploadBps = nil
        snapshot.downloadBps = nil
        snapshot.sampledAt = nil
        snapshot.isConnected = false
        snapshot.trafficComparison = nil; snapshot.speedHistory = []
        snapshot.uploadSpeedHistory = []
        lastTrafficAt = nil
    }

    private func clearLiveValues() {
        snapshot.connectionCount = nil
        cancelAutomaticLatency()
        clearSpeeds()
        snapshot.nodeName = nil
        snapshot.groupName = nil
        snapshot.latencyMS = nil
    }

    private func connectionState(connected: Bool) -> String {
        if preferenceError { return "暂时无法读取 FlClash 配置" }
        if !snapshot.isRunning { return "FlClash 未运行" }
        if !controllerEnabled { return "等待开启 FlClash 本机接口" }
        if let controllerIssue { return controllerIssue }
        return connected ? "实时连接" : "本机接口连接中"
    }

    private func updateConnectionState() {
        let state = connectionState(connected: snapshot.isConnected)
        if snapshot.connectionState != state { snapshot.connectionState = state }
    }
}

/// Keep the gate local to this WebSocket so a replacement stream always has a fresh baseline.
struct TrafficCadence {
    let lightweight: Bool
    var intervalMS: Int { lightweight ? 3000 : 1000 }
    var maximumGap: TimeInterval { lightweight ? 10 : 5 }
    private var lastAccepted: TimeInterval?

    init(lightweight: Bool) { self.lightweight = lightweight }

    mutating func accepts(_ time: TimeInterval) -> Bool {
        // Some controllers ignore interval. Drop early frames before UTF-8 conversion and JSON decoding.
        if lightweight, let lastAccepted, time >= lastAccepted, time - lastAccepted < 2.7 { return false }
        lastAccepted = time
        return true
    }
}

/// Global counters include closed connections. Do not sum changing live totals.
struct DualTrafficSampler {
    private(set) var connectionCount: Int?
    private var proxySampler = ProxyTrafficSampler()
    private var previous: (time: Double, up: Double, down: Double)?

    mutating func sample(_ data: Data, proxyTypes: [String: String],
                         time: Double = ProcessInfo.processInfo.systemUptime, date: Date = Date(),
                         maximumGap: TimeInterval = 5) -> TrafficPairPoint? {
        guard time.isFinite, let frame = try? JSONDecoder().decode(ConnectionFrame.self, from: data)
        else { self = Self(); return nil }
        connectionCount = frame.count
        let proxy = proxySampler.sample(frame.rows, proxyTypes: proxyTypes, time: time,
                                        date: date, maximumGap: maximumGap)
        var up: Double?, down: Double?
        if let u = frame.uploadTotal, u.isFinite, u >= 0,
           let d = frame.downloadTotal, d.isFinite, d >= 0 {
            if let old = previous, time > old.time, time - old.time <= maximumGap, u >= old.up, d >= old.down {
                let a = (u - old.up) / (time - old.time), b = (d - old.down) / (time - old.time)
                if a.isFinite, b.isFinite { up = a; down = b }
            }
            previous = (time, u, d)
        } else { previous = nil }
        return TrafficPairPoint(allDown: down, allUp: up, proxyDown: proxy?.downloadBps, proxyUp: proxy?.uploadBps)
    }
}
