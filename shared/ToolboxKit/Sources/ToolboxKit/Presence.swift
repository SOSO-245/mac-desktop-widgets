import AppKit

/// v1 uses mtime-bearing JSON. v2 separates a durable layout from a live reply.
enum ToolboxWire {
    #if TOOLBOX_TESTING
    static let prefix = "test." + ProcessInfo.processInfo.environment["TOOLBOX_TEST_NONCE"]!
    #else
    static let prefix = "local.homeatlas"
    #endif
    static let query = Notification.Name(prefix + ".toolbox.query.v2")
    static let status = Notification.Name(prefix + ".toolbox.status.v2")
    static let startup = Notification.Name(prefix + ".startup.command.v1")
    static let startupReply = Notification.Name(prefix + ".startup.status.v2")

    @MainActor static func sender(_ id: String, pid: Int32) -> Bool {
        #if TOOLBOX_TESTING
        return pid == getpid()
        #else
        return NSRunningApplication(processIdentifier: pid)?.bundleIdentifier == id
        #endif
    }

    @MainActor static func hasLegacyReader(_ id: String) -> Bool {
        #if TOOLBOX_TESTING
        return false
        #else
        return NSRunningApplication.runningApplications(withBundleIdentifier: id).contains { app in
            guard let url = app.bundleURL, let bundle = Bundle(url: url) else { return true }
            return (bundle.object(forInfoDictionaryKey: "ToolboxProtocolVersion") as? Int ?? 1) < 2
        }
        #endif
    }
}

struct LayoutStore {
    let folder: URL
    private(set) var saved: CardPresence?

    /// Commit the in-memory value only after an atomic write succeeds.
    mutating func store(_ state: CardPresence, force: Bool = false) throws -> Bool {
        guard force || saved?.sameLayout(as: state) != true else { return false }
        let bytes = try JSONEncoder().encode(state)
        if saved == nil || !FileManager.default.fileExists(atPath: folder.path) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try bytes.write(to: folder.appendingPathComponent(state.id + ".json"), options: .atomic)
        saved = state
        return true
    }
}

@MainActor public final class ToolboxPublisher: NSObject {
    private var store = LayoutStore(folder: GridPreferences.folder.appendingPathComponent("status"))
    private var snapshot: (() -> CardPresence?)?
    private var scheduled: DispatchWorkItem?
    private var legacyTimer: Timer?
    private var lastReply = Date.distantPast
    private var lastLayout: CardPresence?
    public override init() { super.init() }

    public func start(_ snapshot: @escaping () -> CardPresence?) {
        guard self.snapshot == nil else { return }
        self.snapshot = snapshot
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(answer), name: ToolboxWire.query, object: nil)
        for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification,
                     NSWindow.didResizeNotification, NSWindow.didChangeOcclusionStateNotification,
                     NSWindow.didMiniaturizeNotification, NSWindow.didDeminiaturizeNotification,
                     NSApplication.didChangeScreenParametersNotification, UserDefaults.didChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(stateChanged(_:)), name: name, object: nil)
        }
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                     NSWorkspace.didWakeNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(checkReaders), name: name, object: nil)
        }
        checkReaders()
        publish()
        schedule()
    }

    // Defaults can be written on a background queue. Only sample windows on the main actor.
    @objc nonisolated private func stateChanged(_ note: Notification) {
        Task { @MainActor [weak self] in self?.schedule() }
    }

    private func schedule() {
        guard scheduled == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.scheduled = nil
            self?.publish()
        }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    @objc private func checkReaders() {
        legacyTimer?.invalidate()
        legacyTimer = nil
        let water = ["local.homeatlas.HomeEnergy", "local.homeatlas.MacVitals"].contains(Bundle.main.bundleIdentifier ?? "")
        let needsWater = water && ToolboxWire.hasLegacyReader("local.homeatlas.CodexResets")
        if needsWater || ToolboxWire.hasLegacyReader("local.homeatlas.Toolbox") {
            let interval: TimeInterval = needsWater ? 2 : 5
            legacyTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.send(ack: false, legacy: true) }
            }
            send(ack: false, legacy: true)
        }
        schedule()
    }

    @objc private func answer() {
        guard abs(lastReply.timeIntervalSinceNow) > 0.12 else { return }
        lastReply = Date()
        publish(ack: true)
    }

    public func publish(ack: Bool = false) { send(ack: ack, legacy: false) }

    private func send(ack: Bool, legacy: Bool) {
        guard let state = snapshot?(), state.frame.valid else { return }
        let changed = lastLayout?.sameLayout(as: state) != true
        _ = try? store.store(state, force: legacy)
        guard changed || ack, let data = try? JSONEncoder().encode(state) else { return }
        lastLayout = state
        DistributedNotificationCenter.default().postNotificationName(
            ToolboxWire.status, object: state.id,
            userInfo: ["data": data, "pid": Int(getpid())], deliverImmediately: true)
    }
}

@MainActor public final class ToolboxPresenceCache: NSObject {
    public static let shared = ToolboxPresenceCache()
    public var onUpdate: (() -> Void)?
    private var replies: [String: (CardPresence, Int32)] = [:]
    private var lastQuery = Date.distantPast
    private override init() {
        super.init()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(receive(_:)), name: ToolboxWire.status, object: nil)
    }

    public func request() {
        guard abs(lastQuery.timeIntervalSinceNow) > 0.25 else { return }
        lastQuery = Date()
        DistributedNotificationCenter.default().postNotificationName(ToolboxWire.query, object: nil, userInfo: nil, deliverImmediately: true)
    }

    @objc private func receive(_ note: Notification) {
        guard let id = note.object as? String, ToolModule.all.contains(where: { $0.id == id }),
              let data = note.userInfo?["data"] as? Data, let pid = note.userInfo?["pid"] as? Int32,
              ToolboxWire.sender(id, pid: pid),
              let state = Self.decode(data, id: id, maxAge: 5) else { return }
        if let (previous, sender) = replies[id], sender == pid,
           previous.updated > state.updated, previous.updated.timeIntervalSinceNow <= 0 { return }
        replies[id] = (state, pid)
        onUpdate?()
    }

    nonisolated static func decode(_ data: Data, id: String, maxAge: TimeInterval) -> CardPresence? {
        guard data.count < 8192, let s = try? JSONDecoder().decode(CardPresence.self, from: data),
              s.id == id, s.frame.valid, ["small","medium","large"].contains(s.size),
              abs(s.updated.timeIntervalSinceNow) < maxAge else { return nil }
        return s
    }

    public func fresh(id: String, maxAge: TimeInterval) -> CardPresence? {
        guard ToolModule.all.contains(where: { $0.id == id }) else { return nil }
        if let (s, pid) = replies[id], ToolboxWire.sender(id, pid: pid) {
            return abs(s.updated.timeIntervalSinceNow) < maxAge ? s : nil
        }
        // Legacy cards do not reply to v2. Never promote an expired file to a live reply.
        guard ToolboxWire.hasLegacyReader(id) else { return nil }
        let file = GridPreferences.folder.appendingPathComponent("status/" + id + ".json")
        guard let bytes = try? Data(contentsOf: file) else { return nil }
        return Self.decode(bytes, id: id, maxAge: maxAge)
    }
}
