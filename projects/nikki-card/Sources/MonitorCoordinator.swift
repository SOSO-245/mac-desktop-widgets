import Foundation
import Combine
#if UNIFIED_DESK
import LocalAuthentication
#endif

@MainActor
final class MonitorCoordinator: ObservableObject {
    @Published var snapshot = MonitorSnapshot()
    @Published var proxies: [String:[String:Any]] = [:]
    @Published var providers: [String:[String:Any]] = [:]
    @Published var switching = false
    @Published var actionMessage = ""
    @Published private(set) var profiles: ConnectionProfiles
    private(set) var settings: ConnectionSettings
    private let makeAPI: ((ConnectionSettings) -> NikkiAPI)?
    private let refreshDefaults: UserDefaults

    init(profiles: ConnectionProfiles = .load(),
         refreshDefaults: UserDefaults = .standard,
         makeAPI: ((ConnectionSettings) -> NikkiAPI)? = nil) {
        self.profiles = profiles
        self.settings = profiles.connection(profiles.selected)
        self.makeAPI = makeAPI
        self.refreshDefaults = refreshDefaults
        #if UNIFIED_DESK
        loadStartupAccess()
        #endif
        loadRefreshInterval()
    }
    var source: MonitorSource { profiles.selected }
    var dashboard: String { profiles.dashboards[source.rawValue] ?? "" }
    func selectSource(_ target: MonitorSource) {
        guard target != source else { return }
        stop()
        profiles.entries[source.rawValue] = settings
        profiles.selected = target; profiles.save()
        settings = profiles.connection(target)
        switching = false; actionMessage = ""; subscriptionRefreshMessage = ""
        proxies = [:]; providers = [:]; snapshot = MonitorSnapshot()
        connect(interactive: false)
    }
    private(set) var api: NikkiAPI?
    var client: ProxyClient { .nikki }
    @Published var subscriptionRefreshing = false
    @Published var subscriptionRefreshMessage = ""
    @Published private(set) var subscriptionRefreshInterval = 0
    private var subscriptionTask: Task<Void,Never>?
    private var automaticRefreshInFlight = false
    private var intervalKey: String {
        #if UNIFIED_DESK
        // A legacy app's schedule must not opt the new host into controller PUTs.
        return "hosted.providerRefresh.v1." + source.rawValue + "." + Data(settings.endpoint.utf8).base64EncodedString()
        #else
        return "subscriptionRefreshSeconds"
        #endif
    }
    private func loadRefreshInterval() {
        let stored = refreshDefaults.object(forKey: intervalKey) as? Int
        #if UNIFIED_DESK
        subscriptionRefreshInterval = stored.flatMap { SubscriptionRefreshPolicy.intervals.contains($0) ? $0 : nil } ?? 0
        #else
        subscriptionRefreshInterval = SubscriptionRefreshPolicy.interval(stored)
        #endif
    }
    func setSubscriptionRefreshInterval(_ seconds: Int) {
        #if UNIFIED_DESK
        guard SubscriptionRefreshPolicy.intervals.contains(seconds),
              (try? ConnectionSettings.normalized(settings.endpoint)) != nil else { return }
        if seconds == 0 && automaticRefreshInFlight {
            subscriptionTask?.cancel()
            subscriptionTask = nil
            subscriptionRefreshing = false
            automaticRefreshInFlight = false
        }
        #endif
        subscriptionRefreshInterval = SubscriptionRefreshPolicy.interval(seconds)
        refreshDefaults.set(subscriptionRefreshInterval, forKey: intervalKey)
        subscriptionRefreshMessage = subscriptionRefreshInterval == 0 ? "套餐定时刷新已关闭" : "已设置" + SubscriptionRefreshPolicy.title(subscriptionRefreshInterval)
    }
    func refreshSubscription(manual: Bool = true) {
        guard manual || subscriptionRefreshInterval > 0 else { return }
        guard subscriptionTask == nil, snapshot.isConnected, let api else { return }
        guard let name = NikkiData.matchingProvider(group: settings.group, selected: settings.provider, proxies: proxies, providers: providers),
              let provider = providers[name], (provider["vehicleType"] as? String)?.lowercased() == "http" else {
            if manual { subscriptionRefreshMessage = "当前未匹配到可更新的网络订阅" }; return
        }
        let now = Date(), key = SubscriptionRefreshPolicy.key(endpoint: settings.endpoint, provider: name)
        let attempted = refreshDefaults.object(forKey: key) as? Date
        var value = MonitorSnapshot(); NikkiData.subscription(provider, snapshot: &value)
        guard SubscriptionRefreshPolicy.due(now: now, updated: value.subscriptionUpdatedAt, attempted: attempted, interval: subscriptionRefreshInterval, manual: manual) else {
            if manual { subscriptionRefreshMessage = "刚刚已请求刷新，请稍候" }; return
        }
        let token = generation
        automaticRefreshInFlight = !manual
        subscriptionRefreshing = true; subscriptionRefreshMessage = "正在更新套餐…"
        subscriptionTask = Task {
            guard generation == token, !Task.isCancelled, manual || subscriptionRefreshInterval > 0 else { return }
            refreshDefaults.set(now, forKey: key)
            do {
                _ = try await api.json(["providers", "proxies", name], method: "PUT")
                guard generation == token, !Task.isCancelled else { return }
                let fresh = try await api.json(["providers", "proxies", name])
                guard generation == token, !Task.isCancelled else { return }
                providers[name] = fresh; applySubscription()
                subscriptionRefreshMessage = "套餐已刷新 · " + Date().formatted(date: .omitted, time: .shortened)
            } catch {
                guard generation == token, !Task.isCancelled else { return }
                subscriptionRefreshMessage = "套餐刷新失败，保留已有读数；下个周期再试"
            }
            subscriptionRefreshing = false; subscriptionTask = nil; automaticRefreshInFlight = false
        }
    }
    private var timer: Task<Void,Never>?
    private var polling: Task<Void,Never>?
    private var stream: Task<Void,Never>?
    private var socket: URLSessionWebSocketTask?
    private var lastTraffic: Date?
    private var trafficScope = TrafficScope.load()
    private var proxySampler = DualTrafficSampler()
    private var proxyTypes = [String: String]()
    private var lightweight = false
    private var resting = false
    #if UNIFIED_DESK
    func setActivity(lightweight: Bool, resting: Bool) {
        let modeChanged = self.lightweight != lightweight
        guard modeChanged || self.resting != resting else { return }
        self.lightweight = lightweight
        self.resting = resting
        guard let api else { return }
        if resting || modeChanged {
            socket?.cancel(with: .goingAway, reason: nil)
            stream?.cancel()
            socket = nil
            stream = nil
            lastTraffic = nil
            proxySampler = DualTrafficSampler()
            snapshot.uploadBps = nil
            snapshot.downloadBps = nil
            snapshot.trafficComparison = nil
            snapshot.speedHistory = []
            snapshot.uploadSpeedHistory = []
            snapshot.connectionCount = nil
        }
        if !resting {
            if snapshot.isConnected, stream == nil { startTraffic(api, token: generation) }
            refresh()
        }
        schedulePolling()
    }
    #endif
    func setTrafficScope(_ value: TrafficScope) {
        guard value != trafficScope else { return }
        trafficScope=value
        UserDefaults.standard.set(value.rawValue,forKey:"nikkiTrafficScope")
        snapshot.trafficScope=value
        snapshot.selectTrafficComparison()
    }
    private var topLevelNodes: Set<String> = []
    private var delayTask: Task<Void, Never>?
    private var delayRequestID: UUID?
    private var currentDelayTarget: NikkiDelayTarget?
    private var lastDelayAttempt: ContinuousClock.Instant?
    @Published private(set) var testingTarget: NikkiDelayTarget?
    @Published private(set) var nodeTestMessage = ""
    private struct DelayReading {
        let milliseconds: Int?
        let measuredAt: ContinuousClock.Instant
    }
    @Published private var delayReadings: [NikkiDelayTarget: DelayReading] = [:]

    func delayTarget(_ name: String) -> NikkiDelayTarget? {
        NikkiDelayTarget.resolve(name, proxies: proxies, providers: providers, topLevel: topLevelNodes)
    }
    func nodeDelay(_ name: String) -> Int? {
        guard let target = delayTarget(name) else { return nil }
        return displayDelay(target)
    }
    private func displayDelay(_ target: NikkiDelayTarget) -> Int? {
        if let reading = delayReadings[target], ContinuousClock.now - reading.measuredAt < .seconds(120) {
            return reading.milliseconds
        }
        return NikkiData.recentDelay(proxies[target.node])
    }
    #if UNIFIED_DESK
    private var pickerDelayID: UUID?

    func nodePickerClosed() {
        // An automatic card probe shares the same transport. Only cancel a manual picker probe.
        if let pickerDelayID, pickerDelayID == delayRequestID {
            if testingTarget == currentDelayTarget {
                snapshot.latencyKind = snapshot.latencyMS == nil ? "等待测速" : "最近测速"
            }
            cancelDelay()
        } else if !nodeTestMessage.isEmpty {
            nodeTestMessage = ""
        }
    }
    #endif
    private func cancelDelay() {
        delayTask?.cancel()
        delayTask = nil
        delayRequestID = nil
        testingTarget = nil
        nodeTestMessage = ""
    }
    private func updateNodeDelay(force: Bool = false) {
        let target = delayTarget(settings.group)
        if target != currentDelayTarget || force {
            cancelDelay()
            currentDelayTarget = target
            lastDelayAttempt = nil
        }
        guard let target else {
            snapshot.latencyMS = nil
            snapshot.latencyKind = "当前线路不支持节点测速"
            return
        }
        snapshot.latencyMS = displayDelay(target)
        if testingTarget == target {
            snapshot.latencyKind = "正在测速"
        } else if let reading = delayReadings[target], ContinuousClock.now - reading.measuredAt < .seconds(120) {
            snapshot.latencyKind = reading.milliseconds == nil ? "测速未成功" : "主动测速"
        } else {
            snapshot.latencyKind = snapshot.latencyMS == nil ? "等待测速" : "最近测速"
        }
        guard !resting, !switching, testingTarget == nil,
              lastDelayAttempt.map({ ContinuousClock.now - $0 >= .seconds(30) }) ?? true else { return }
        measure(target)
    }
    func testNode(_ name: String) {
        guard !switching, testingTarget == nil, let target = delayTarget(name) else { return }
        measure(target, manual: true)
    }
    private func measure(_ target: NikkiDelayTarget, manual: Bool = false) {
        guard snapshot.isConnected, let api, delayTask == nil else { return }
        let requestID = UUID()
        let token = generation
        delayRequestID = requestID
        #if UNIFIED_DESK
        pickerDelayID = manual ? requestID : nil
        #endif
        testingTarget = target
        if target == currentDelayTarget {
            lastDelayAttempt = .now
            snapshot.latencyKind = "正在测速"
        }
        if manual { nodeTestMessage = "正在测速…" }
        delayTask = Task {
            #if UNIFIED_DESK
            guard generation == token, delayRequestID == requestID, !Task.isCancelled else { return }
            #endif
            let delay = try? await api.measure(target)
            guard generation == token, delayRequestID == requestID, !Task.isCancelled else { return }
            delayTask = nil
            delayRequestID = nil
            testingTarget = nil
            let now = ContinuousClock.now
            delayReadings = delayReadings.filter { now - $0.value.measuredAt < .seconds(120) }
            if delayReadings.count >= 64, let oldest = delayReadings.min(by: { $0.value.measuredAt < $1.value.measuredAt }) {
                delayReadings.removeValue(forKey: oldest.key)
            }
            delayReadings[target] = DelayReading(milliseconds: delay, measuredAt: now)
            if target == currentDelayTarget {
                snapshot.latencyMS = delay
                snapshot.latencyKind = delay == nil ? "测速未成功" : "主动测速"
            }
            if manual { nodeTestMessage = delay.map { "测速完成 · \($0) ms" } ?? "测速未成功，可重试" }
        }
    }

    private var generation = UUID()
    var groups: [String] { proxies.keys.filter { proxies[$0]?["type"] as? String == "Selector" }.sorted() }
    var subscriptions: [String] { providers.keys.filter { providers[$0]?["subscriptionInfo"] != nil }.sorted() }
    #if UNIFIED_DESK
    @Published private(set) var needsAccess = false
    @Published private(set) var restoreOnLaunch = false
    private var startupChecked = false

    private func loadStartupAccess() {
        restoreOnLaunch = NikkiStartupAccess.enabled(source: source, endpoint: settings.endpoint, defaults: refreshDefaults)
    }
    func setRestoreOnLaunch(_ enabled: Bool) {
        NikkiStartupAccess.set(enabled, source: source, endpoint: settings.endpoint, defaults: refreshDefaults)
        loadStartupAccess()
    }

    private var accessContext: LAContext?
    private var accessTask: Task<Void, Never>?
    var readCredential: @Sendable (String, LAContext) throws -> String = {
        try Vault.readForHost($0, context: $1)
    }
    func retryAccess() {
        guard needsAccess && accessTask == nil else { return }
        connect(interactive: true)
    }
    func start() {
        guard accessTask == nil, api == nil else { return }
        loadStartupAccess()
        let restore = !startupChecked && restoreOnLaunch
        startupChecked = true
        connect(interactive: restore)
    }
    #else
    func start() { connect(interactive: false) }
    #endif
    private func connect(interactive: Bool, suppliedSecret: String? = nil) {
        stop()
        #if UNIFIED_DESK
        loadStartupAccess()
        #endif
        loadRefreshInterval()
        snapshot.trafficScope = trafficScope
        guard (try? ConnectionSettings.normalized(settings.endpoint)) != nil else {
            snapshot.connectionState = "请在设置中填写控制接口"; return
        }
        if let makeAPI { activate(makeAPI(settings)); return }
        #if UNIFIED_DESK
        if let suppliedSecret, Vault.validSecret(suppliedSecret) {
            activate(NikkiAPI(settings: settings, secret: suppliedSecret))
            return
        }
        let context = LAContext()
        context.interactionNotAllowed = !interactive
        if interactive { context.localizedReason = "允许桌面工具箱读取已保存的 Nikki 连接密钥" }
        accessContext = context
        snapshot.connectionState = "正在检查 Nikki 连接授权"
        let token = generation, endpoint = settings.endpoint, read = readCredential
        accessTask = Task { [weak self] in
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                Result { try read(endpoint, context) }
            }.value
            guard let self, !Task.isCancelled, token == self.generation else { return }
            self.accessTask = nil
            self.accessContext = nil
            context.invalidate()
            guard case .success(let secret) = result, Vault.validSecret(secret) else {
                self.needsAccess = true
                self.snapshot.isConnected = false
                if interactive, case .failure(Vault.ReadFailure.denied) = result {
                    self.setRestoreOnLaunch(false)
                    self.snapshot.connectionState = "授权已取消或被拒绝，启动恢复已关闭。可手动重试。"
                } else {
                    self.snapshot.connectionState = "未获得 Nikki 密钥，请在设置中授权读取或填写新密钥"
                }
                return
            }
            self.activate(NikkiAPI(settings: self.settings, secret: secret))
        }
        #else
        activate(NikkiAPI(settings: settings, secret: Vault.read(settings.endpoint)))
        #endif
    }
    private func activate(_ connection: NikkiAPI) {
        api = connection
        refresh()
        schedulePolling()
    }
    private func schedulePolling() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                let seconds: UInt64 = self?.resting == true ? 60 :
                    (self?.lightweight == true ? (self?.snapshot.isConnected == true ? 12 : 30) : 5)
                do { try await Task.sleep(nanoseconds: seconds * 1_000_000_000) } catch { return }
                guard let self else { return }
                if let last = self.lastTraffic, Date().timeIntervalSince(last) > (self.lightweight ? 10 : 8) {
                    self.socket?.cancel(with: .goingAway, reason: nil); self.stream?.cancel(); self.stream = nil; self.socket = nil
                    self.snapshot.uploadBps = nil; self.snapshot.downloadBps = nil
                    self.snapshot.trafficComparison = nil; snapshot.speedHistory = []; self.snapshot.uploadSpeedHistory = []; self.lastTraffic = nil
                }
                self.refresh(checkSchedule: true)
            }
        }
    }
    func stop() {
        #if UNIFIED_DESK
        accessTask?.cancel()
        accessTask = nil
        accessContext?.invalidate()
        accessContext = nil
        needsAccess = false
        #endif
        automaticRefreshInFlight = false
        cancelDelay()
        delayReadings = [:]
        proxyTypes.removeAll()
        proxySampler = DualTrafficSampler()
        topLevelNodes = []
        currentDelayTarget = nil
        lastDelayAttempt = nil
        nodeTestMessage = ""
        generation = UUID(); subscriptionTask?.cancel(); subscriptionTask = nil; subscriptionRefreshing = false; timer?.cancel(); polling?.cancel(); stream?.cancel()
        timer = nil; polling = nil; stream = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil; api?.close(); api = nil; lastTraffic = nil
    }
    func save(_ new: ConnectionSettings, secret: String?, dashboard: String? = nil) throws {
        var new = new; new.endpoint = try ConnectionSettings.normalized(new.endpoint)
        if let dashboard { _ = try ConnectionProfiles.dashboardURL(dashboard) }
        if let secret { try Vault.save(secret, endpoint: new.endpoint) }
        #if UNIFIED_DESK
        if settings.endpoint != new.endpoint { setRestoreOnLaunch(false) }
        #endif
        profiles.entries[source.rawValue] = new
        if let dashboard { profiles.dashboards[source.rawValue] = dashboard }
        profiles.save()
        switching = false; actionMessage = ""; settings = new; new.save(); proxies = [:]; providers = [:]; snapshot = MonitorSnapshot()
        connect(interactive: false, suppliedSecret: secret)
    }
    private func persistSelection() {
        settings.save(); profiles.entries[source.rawValue] = settings; profiles.save()
    }
    func chooseGroup(_ group: String) {
        guard !switching, groups.contains(group) else { return }
        settings.group = group; persistSelection(); applyProxies(); refresh()
    }
    func chooseProvider(_ name: String) {
        settings.provider = name; persistSelection(); applySubscription()
    }
    private func applyProxies(forceDelay: Bool = false) {
        let group = settings.group
        snapshot.groupName = group
        snapshot.nodeName = NikkiData.leaf(group, proxies: proxies)
        updateNodeDelay(force: forceDelay)
        snapshot.routeIdentity = settings.endpoint + "|" + group + "|" + proxies.keys.sorted().compactMap { name in
            (proxies[name]?["now"] as? String).map { name + ":" + $0 }
        }.joined(separator: "|")
        if proxies[group] == nil { snapshot.metadataIssue = "请选择策略组" } else { snapshot.metadataIssue = nil }
        applySubscription()
    }
    private func applySubscription() {
        let chosen = NikkiData.matchingProvider(group:settings.group, selected:settings.provider, proxies:proxies, providers:providers)
        snapshot.profileName = chosen ?? (subscriptions.isEmpty ? "旁路由" : "未匹配套餐")
        NikkiData.subscription(chosen.flatMap { providers[$0] }, snapshot: &snapshot)
    }
    func refresh() {
        #if UNIFIED_DESK
        // Opening a card, restoring access and pressing refresh are read-only.
        refresh(checkSchedule: false)
        #else
        refresh(checkSchedule: true)
        #endif
    }
    private func refresh(checkSchedule: Bool) {
        guard polling == nil, !switching, let api else { return }
        let token = generation
        polling = Task {
            do {
                let data = try await api.json(["proxies"])
                guard generation == token, !Task.isCancelled else { return }
                guard let p = data["proxies"] as? [String:[String:Any]] else { throw URLError(.cannotParseResponse) }
                snapshot.isConnected = true; snapshot.isRunning = true
                snapshot.connectionState = "已连接 " + source.title; snapshot.sampledAt = Date()
                if !resting, stream == nil { startTraffic(api, token: token) }
                let providerResponse = try? await api.json(["providers","proxies"])
                guard generation == token, !Task.isCancelled else { return }
                providers = providerResponse?["providers"] as? [String:[String:Any]] ?? [:]
                topLevelNodes = Set(p.keys)
                proxies = NikkiData.includingProviderNodes(p, providers: providers)
                proxyTypes = proxies.compactMapValues { $0["type"] as? String }
                applyProxies()
                if checkSchedule { refreshSubscription(manual: false) }
                if !lightweight {
                    let connections = try? await api.responseData(["connections"])
                    guard generation == token, !Task.isCancelled else { return }
                    snapshot.connectionCount = ConnectionMetrics.countResponse(connections)
                }
            } catch {
                guard generation == token, !Task.isCancelled else { return }
                cancelDelay()
                currentDelayTarget = nil
                lastDelayAttempt = nil
                delayReadings = [:]
                snapshot.isConnected = false; snapshot.connectionState = (error as? APIError)?.localizedDescription ?? ((error as? URLError)?.code == .notConnectedToInternet ? "请允许本地网络访问" : "旁路由暂时无法连接")
                snapshot.connectionCount = nil; snapshot.nodeName = nil; snapshot.latencyMS = nil; snapshot.uploadBps = nil; snapshot.downloadBps = nil
                snapshot.trafficComparison = nil; snapshot.speedHistory = []; snapshot.uploadSpeedHistory = []
                proxies = [:]; providers = [:]; applySubscription()
                socket?.cancel(with: .goingAway, reason: nil); stream?.cancel(); stream = nil; socket = nil
            }
            guard generation == token else { return }; polling = nil
        }
    }
    private func startTraffic(_ api: NikkiAPI, token: UUID) {
        proxySampler = DualTrafficSampler()
        var cadence = TrafficCadence(lightweight: lightweight)
        guard let request = try? api.request(["connections"], query:[URLQueryItem(name:"interval",value:String(cadence.intervalMS))], websocket:true) else { return }
        let socket = api.session.webSocketTask(with: request); socket.maximumMessageSize = 8_000_000; self.socket = socket; socket.resume(); lastTraffic = Date()
        stream = Task {
            do {
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    guard generation == token, !Task.isCancelled, self.socket === socket else { return }
                    let time = ProcessInfo.processInfo.systemUptime
                    guard cadence.accepts(time) else { continue }
                    let data: Data
                    switch message { case .data(let d): data = d; case .string(let s): data = Data(s.utf8); @unknown default: continue }
                    guard let pair = proxySampler.sample(data, proxyTypes: proxyTypes, time: time, maximumGap: cadence.maximumGap) else {
                        if lightweight { snapshot.connectionCount = nil }
                        snapshot.uploadBps=nil;snapshot.downloadBps=nil
                        snapshot.speedHistory=[];snapshot.uploadSpeedHistory=[];snapshot.trafficComparison=nil
                        continue
                    }
                    let now = Date()
                    var next = snapshot
                    next.recordTrafficComparison(pair)
                    if lightweight { next.connectionCount = proxySampler.connectionCount }
                    next.sampledAt = now
                    lastTraffic = now
                    snapshot = next
                }
            } catch {
                guard generation == token, !Task.isCancelled, self.socket === socket else { return }
                snapshot.uploadBps = nil; snapshot.downloadBps = nil
                snapshot.trafficComparison = nil; snapshot.speedHistory = []; snapshot.uploadSpeedHistory = []
                stream = nil; self.socket = nil
            }
        }
    }
    func select(node: String) {
        guard !switching, let api, snapshot.isConnected else { return }
        let group = settings.group, token = generation
        switching = true; actionMessage = "正在切换…"
        nodeTestMessage = ""
        cancelDelay()
        polling?.cancel()
        polling = nil
        Task {
            do {
                try await api.select(group: group, node: node)
                guard generation == token else { return }
                var proxy = proxies[group]
                proxy?["now"] = node
                proxies[group] = proxy
                switching = false
                actionMessage = "已切换到 \(node)"
                applyProxies(forceDelay: true)
            } catch {
                guard generation == token else { return }
                actionMessage = (error as? APIError)?.localizedDescription ?? "切换失败，请检查连接"
            }
            switching = false
            refresh()
        }
    }
}
