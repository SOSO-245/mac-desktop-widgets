import AppKit
import SwiftUI

struct ReactionHeart: Identifiable {
    let id = UUID()
    let platform: ResetPlatform
    let local: Bool
    let born: Date
    let drift: Double
    let rise: Double
    let size: Double
    let tilt: Double
    let burstAngle: Double
    let burstSpread: Double
    let burstDistance: Double

    init(
        platform: ResetPlatform = .codex,
        local: Bool = false,
        born: Date = Date(),
        drift: Double = Double.random(in: -65...65),
        rise: Double = Double.random(in: 65...155),
        size: Double = Double.random(in: 12...21),
        tilt: Double = Double.random(in: -25...25)
    ) {
        self.platform = platform
        self.local = local
        self.born = born
        self.drift = drift
        self.rise = rise
        self.size = size
        self.tilt = tilt
        burstAngle = Double.random(in: 0..<(2 * .pi))
        burstSpread = Double.random(in: (.pi / 3)...(5 * .pi / 3))
        burstDistance = Double.random(in: 24...44)
    }
}

private struct NudgePostReply: Decodable {
    let count: Int
    let cycle: String?
    let since: String?
}

@MainActor final class LiveReactions: ObservableObject {
    @Published var count: Int?
    @Published var connected = false
    @Published var hearts: [ReactionHeart] = []
    @Published var since: Date?
    @Published var sending = false
    @Published var sendError = false

    let platform: ResetPlatform
    let isDemo: Bool

    private var ownRequests: Set<String> = []
    private var pendingLocalEchoes = 0
    private var active = false
    @Published private(set) var realtimePaused = false
    private var tracker = ReactionTracker()
    private var worker: Task<Void, Never>?
    private var socket: URLSessionWebSocketTask?
    private var pulse: Timer?
    #if UNIFIED_DESK
    private var localEnabled = false

    // Local feedback never needs a listener or a repeating timer.
    func configure(visible: Bool, local: Bool, remote: Bool) {
        localEnabled = visible && local
        if !localEnabled && hearts.contains(where: \.local) {
            hearts.removeAll(where: \.local)
        }
        setWatching(visible, paused: !remote || !visible)
    }

    func shutdown() {
        configure(visible: false, local: false, remote: false)
        session.invalidateAndCancel()
    }
    private var pending = 0 {
        didSet {
            guard pending > 0 && active else {
                pulse?.invalidate()
                pulse = nil
                return
            }
            guard pulse == nil else { return }
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.emit() }
            }
            RunLoop.main.add(t, forMode: .common)
            pulse = t
        }
    }
    #else
    private var pending = 0
    #endif
    private let session: URLSession

    init(platform: ResetPlatform = .codex, demo: Bool = false, session: URLSession? = nil) {
        self.platform = platform
        self.isDemo = demo
        if demo {
            count = platform == .codex ? 24047 : 5855
            since = Date()
        }
        if let session {
            self.session = session
            return
        }
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 12
        c.urlCache = nil
        c.httpCookieStorage = nil
        self.session = URLSession(configuration: c)
    }

    var heartColor: Color {
        platform == .codex
            ? Color(red: 1.0, green: 0.35, blue: 0.64)
            : Color(red: 0.18, green: 0.80, blue: 1.0)
    }

    // Pause only live reactions. The model still refreshes reset times and
    // historical pace independently, and the user may always send one reaction.
    func setWatching(_ visible: Bool, paused: Bool) {
        if realtimePaused != paused { realtimePaused = paused }
        setActive(visible && !paused)
    }

    func setActive(_ enabled: Bool) {
        guard active != enabled else { return }
        active = enabled
        if !enabled {
            worker?.cancel(); worker = nil
            socket?.cancel(with: .goingAway, reason: nil); socket = nil
            pulse?.invalidate(); pulse = nil
            pending = 0
            hearts.removeAll { !$0.local }
            connected = false
            return
        }
        #if !UNIFIED_DESK
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.emit() }
        }
        RunLoop.main.add(t, forMode: .common)
        pulse = t
        #endif
        if isDemo {
            connected = true
            pending = 1
            return
        }
        // Keep the last displayed count, but never replay increments from a hidden card.
        tracker = ReactionTracker()
        worker = Task { [weak self] in await self?.listen() }
    }

    private func receive(_ data: Data, animate: Bool, ownID: String? = nil) {
        guard data.count < 262144,
              let value = try? JSONDecoder().decode(ReactionCount.self, from: data),
              value.valid else { return }
        receiveCount(value, rawData: data, animate: animate, ownID: ownID)
    }

    private func receiveCount(_ value: ReactionCount, rawData: Data? = nil, animate: Bool, ownID: String? = nil) {
        guard value.valid else { return }
        var excluded = 0
        if let ownID, ownRequests.remove(ownID) != nil { excluded += 1 }
        if let rawData, let object = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] {
            var ids = (object["events"] as? [[String: Any]] ?? []).compactMap { $0["request_id"] as? String }
            if let id = object["request_id"] as? String { ids.append(id) }
            for id in Set(ids) {
                if ownRequests.remove(id) != nil { excluded += 1 }
            }
        }
        let rawDelta = tracker.accept(value, animate: animate)
        if platform == .antigravity && pendingLocalEchoes > 0 {
            let localUsed = min(rawDelta, pendingLocalEchoes)
            pendingLocalEchoes -= localUsed
            excluded += localUsed
        }
        let delta = max(0, rawDelta - excluded)
        count = tracker.value?.count
        since = tracker.value?.date
        guard active, animate, delta > 0 else { return }
        // Bounded animation queue; never allocate a particle array from an untrusted counter.
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pending = min(1000, pending + min(delta, 1000))
        }
    }

    func thank() {
        guard !sending else { return }
        #if UNIFIED_DESK
        if localEnabled && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            appendHeart(local: true)
        }
        #else
        if active && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pending = min(isDemo ? 40 : 1000, pending + 1)
        }
        #endif
        if isDemo {
            count = (count ?? (platform == .codex ? 24047 : 5855)) + 1
            return
        }
        sending = true
        sendError = false
        if platform == .codex {
            thankCodex()
        } else {
            thankAntigravity()
        }
    }

    private func thankCodex() {
        let id = UUID().uuidString
        ownRequests.insert(id)
        Task {
            do {
                var request = URLRequest(url: URL(string: "https://codex-resets.com/api/reset-requests")!, timeoutInterval: 12)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("https://codex-resets.com", forHTTPHeaderField: "Origin")
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["request_id": id, "n": 1])
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      data.count < 262144,
                      let result = try? JSONDecoder().decode(ReactionCount.self, from: data),
                      result.valid else {
                    throw URLError(.badServerResponse)
                }
                receiveCount(result, rawData: data, animate: active && connected, ownID: id)
            } catch {
                sendError = true
            }
            sending = false
            // Leave the ID briefly for a delayed server echo; never retry a failed POST automatically.
            try? await Task.sleep(for: .seconds(30))
            ownRequests.remove(id)
        }
    }

    private func thankAntigravity() {
        pendingLocalEchoes += 1
        Task {
            do {
                // A paused counter may belong to a previous cycle.
                if tracker.value == nil || !connected {
                    var getReq = URLRequest(url: URL(string: "https://resetgemini.com/api/nudge")!, timeoutInterval: 12)
                    getReq.setValue("application/json", forHTTPHeaderField: "Accept")
                    let (getBytes, getResp) = try await session.data(for: getReq)
                    guard let getHttp = getResp as? HTTPURLResponse, getHttp.statusCode == 200,
                          getBytes.count < 262144,
                          let current = try? JSONDecoder().decode(ReactionCount.self, from: getBytes),
                          current.valid else {
                        throw URLError(.badServerResponse)
                    }
                    receiveCount(current, rawData: getBytes, animate: false, ownID: "initial-cycle")
                }
                guard let activeCycle = tracker.value?.cycle_id, !activeCycle.isEmpty else {
                    throw URLError(.badServerResponse)
                }
                var request = URLRequest(url: URL(string: "https://resetgemini.com/api/nudge")!, timeoutInterval: 12)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("https://resetgemini.com", forHTTPHeaderField: "Origin")
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                request.httpBody = try JSONSerialization.data(withJSONObject: ["cycle": activeCycle, "n": 1])
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode),
                      data.count < 262144 else {
                    throw URLError(.badServerResponse)
                }
                let result: ReactionCount
                if let full = try? JSONDecoder().decode(ReactionCount.self, from: data), full.valid {
                    result = full
                } else if let partial = try? JSONDecoder().decode(NudgePostReply.self, from: data) {
                    result = ReactionCount(
                        cycle_id: partial.cycle ?? activeCycle,
                        since: partial.since ?? tracker.value?.since,
                        count: partial.count
                    )
                    guard result.valid else { throw URLError(.badServerResponse) }
                } else {
                    throw URLError(.badServerResponse)
                }
                receiveCount(result, rawData: data, animate: active && connected, ownID: "nudge-post")
            } catch {
                sendError = true
            }
            pendingLocalEchoes = 0
            sending = false
        }
    }

    private func listen() async {
        if platform == .codex {
            await listenCodex()
        } else {
            await listenAntigravity()
        }
    }

    private func listenCodex() async {
        var attempt = 0
        while active && !Task.isCancelled {
            // Initial load and reconnection replace the baseline without replaying old reactions.
            if let (data, response) = try? await session.data(from: URL(string: "https://codex-resets.com/api/reset-requests")!),
               let http = response as? HTTPURLResponse, http.statusCode == 200, !Task.isCancelled {
                receive(data, animate: false)
            }
            guard active, !Task.isCancelled else { return }
            let connection = session.webSocketTask(with: URL(string: "wss://codex-resets.com/api/reset-requests/live")!)
            connection.maximumMessageSize = 262144
            socket = connection
            connection.resume()
            var initial = true
            do {
                while active && !Task.isCancelled {
                    let message = try await connection.receive()
                    guard !Task.isCancelled else { return }
                    let data: Data
                    switch message {
                    case .data(let bytes): data = bytes
                    case .string(let text): data = Data(text.utf8)
                    @unknown default: continue
                    }
                    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          object["type"] as? String == "reset-request-count" else { continue }
                    receive(data, animate: !initial)
                    initial = false
                    connected = true
                    attempt = 0
                }
            } catch {
                guard !Task.isCancelled else { return }
                connected = false
            }
            connection.cancel(with: .goingAway, reason: nil)
            guard !Task.isCancelled else { return }
            attempt = min(attempt + 1, 4)
            try? await Task.sleep(for: .seconds(min(30, pow(2, Double(attempt)))))
        }
    }

    private func listenAntigravity() async {
        var attempt = 0
        var hasBaseline = false
        while active && !Task.isCancelled {
            var ok = false
            var request = URLRequest(url: URL(string: "https://resetgemini.com/api/nudge")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            if let (data, response) = try? await session.data(for: request),
               let http = response as? HTTPURLResponse, http.statusCode == 200, !Task.isCancelled {
                receive(data, animate: hasBaseline)
                if tracker.value != nil {
                    hasBaseline = true
                    connected = true
                    attempt = 0
                    ok = true
                }
            }
            guard !Task.isCancelled else { return }
            if !ok {
                connected = false
                attempt = min(attempt + 1, 4)
            }
            guard active, !Task.isCancelled else { return }
            let delay = ok ? 30.0 : min(60.0, pow(2.0, Double(attempt)) * 2.0)
            try? await Task.sleep(for: .seconds(delay))
        }
    }

    private func appendHeart(local: Bool) {
        // Keep room for immediate feedback even during a burst of public likes.
        if hearts.count >= 40 { hearts.removeFirst() }
        let heart = ReactionHeart(platform: platform, local: local)
        hearts.append(heart)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, let index = self.hearts.firstIndex(where: { $0.id == heart.id }) else { return }
            self.hearts.remove(at: index)
        }
    }

    private func emit() {
        guard active, pending > 0, hearts.count < 40 else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            pending = 0
            return
        }
        let amount = min(pending, min(40 - hearts.count, max(1, pending / 20)))
        for _ in 0..<amount {
            appendHeart(local: false)
            pending -= 1
        }
    }
}

struct ReactionOriginKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let next = nextValue() { value = next }
    }
}

struct ReactionBadge: View {
    @ObservedObject var feed: LiveReactions
    var compact = false

    private var verbLabel: String {
        if feed.platform == .antigravity {
            return compact ? "催重置" : "期待重置"
        }
        return feed.since.map { Date().timeIntervalSince($0) < 86400 } == true ? "感谢" : "期待重置"
    }

    private var sourceTitle: String {
        if compact { return feed.platform == .antigravity ? "预测 ↗" : "来源 ↗" }
        return feed.platform.sourceCredit
    }

    var body: some View {
        HStack(spacing: 4) {
            Button(action: feed.thank) {
                HStack(spacing: 4) {
                    Image(systemName: "heart.fill")
                        .foregroundStyle(feed.heartColor)
                        .anchorPreference(key: ReactionOriginKey.self, value: .bounds) { $0 }
                    Text(verbLabel)
                    Text(feed.count.map { String($0.formatted()) } ?? "—")
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .animation(.easeOut(duration: 0.25), value: feed.count)
                }
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(feed.sending)
            .accessibilityLabel(feed.isDemo ? "演示点赞动画，不发送真实互动" : (feed.platform == .codex ? "发送一次感谢" : "催更一次重置"))
            .accessibilityValue(feed.count.map { $0.formatted() } ?? (feed.realtimePaused ? "实时计数已暂停" : "读取中"))
            .help(feed.isDemo ? "仅本地演示，不发送真实互动" : (feed.platform == .codex ? "点击向原网站发送一次感谢" : "点击向追踪站发送一次催更"))

            Spacer(minLength: 0)
            if feed.realtimePaused && !feed.isDemo {
                Image(systemName: "pause.fill").foregroundStyle(.secondary)
                    .help("已暂停接收他人点赞，点击爱心仍可发送一次")
            } else {
                Circle().fill(feed.connected ? feed.heartColor : Color.gray).frame(width: 4, height: 4)
            }
            if feed.isDemo {
                Text("演示").foregroundStyle(.secondary)
            } else {
                Link(sourceTitle, destination: feed.platform.website).foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 9, weight: .medium))
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .alert("互动未发送", isPresented: $feed.sendError) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("原网站暂时未确认，请稍后再试。不会自动重复提交。监测到的计数保持真实来源。")
        }
        .help(feed.realtimePaused ? "实时互动已暂停，显示上次计数。点击爱心仍可发送一次。" :
              (feed.connected ? "原网站实时计数，爱心颜色区分当前平台" : "正在连接原网站，显示最近收到的计数"))
    }
}

private struct FlyingReactionHeart: View {
    let particle: ReactionHeart
    let drift: Double
    @State private var flying = false

    private var color: Color {
        particle.platform == .codex
            ? Color(red: 1.0, green: 0.35, blue: 0.64)
            : Color(red: 0.18, green: 0.80, blue: 1.0)
    }

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: particle.size))
            .foregroundStyle(color)
            .rotationEffect(.degrees(flying ? particle.tilt : 0))
            .scaleEffect(flying ? 1.2 : 0.6)
            .opacity(flying ? 0 : 0.95)
            .offset(x: flying ? drift : 0, y: flying ? -particle.rise : 0)
            .onAppear { withAnimation(.easeOut(duration: 1.9)) { flying = true } }
    }
}

struct ReactionHearts: View {
    @ObservedObject var feed: LiveReactions
    var origin: Anchor<CGRect>?

    var body: some View {
        GeometryReader { proxy in
            if let origin {
                let bounds = proxy[origin]
                ForEach(feed.hearts) { particle in
                    // Resolve the actual icon center after layout; no guessed card fractions.
                    // Keep sideways drift within the card when the icon sits near its left edge.
                    let margin = particle.size * 0.65 + 3
                    let drift = max(margin - bounds.midX, min(particle.drift, proxy.size.width - margin - bounds.midX))
                    FlyingReactionHeart(particle: particle, drift: drift).position(x: bounds.midX, y: bounds.midY)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .clipped()
    }
}
