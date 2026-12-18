import AppKit
import SwiftUI

/// Keep background sampling and user-facing "shown" state independent from drawing.
@MainActor public final class CardVisibilityGate: NSObject {
    private weak var window: NSWindow?
    private var systemAsleep = false
    private var displaysAsleep = false
    private var sessionAway = false
    private let changed: (Bool) -> Void
    public private(set) var visible = false
    public init(changed: @escaping (Bool) -> Void) { self.changed = changed }

    public func observe(_ next: NSWindow?) {
        guard window !== next || next == nil else { return }
        let local = NotificationCenter.default
        let workspace = NSWorkspace.shared.notificationCenter
        local.removeObserver(self)
        workspace.removeObserver(self)
        if window == nil {
            sessionAway = false
            displaysAsleep = false
            systemAsleep = false
        }
        window = next
        if let next {
            for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                         NSWindow.didDeminiaturizeNotification, NSWindow.didChangeScreenNotification] {
                local.addObserver(self, selector: #selector(event), name: name, object: next)
            }
            for name in [NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
                local.addObserver(self, selector: #selector(event), name: name, object: nil)
            }
            for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.willSleepNotification,
                         NSWorkspace.didWakeNotification, NSWorkspace.screensDidSleepNotification,
                         NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidResignActiveNotification,
                         NSWorkspace.sessionDidBecomeActiveNotification] {
                workspace.addObserver(self, selector: #selector(event), name: name, object: nil)
            }
        }
        refresh()
    }

    @objc private func event(_ note: Notification) {
        switch note.name {
        case NSWorkspace.willSleepNotification: systemAsleep = true
        case NSWorkspace.didWakeNotification: systemAsleep = false
        case NSWorkspace.screensDidSleepNotification: displaysAsleep = true
        case NSWorkspace.screensDidWakeNotification: displaysAsleep = false
        case NSWorkspace.sessionDidResignActiveNotification: sessionAway = true
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionAway = false
        default: break
        }
        refresh()
    }

    private func refresh() {
        let current = window.map {
            $0.isVisible && !$0.isMiniaturized && $0.isOnActiveSpace && $0.occlusionState.contains(.visible)
        } == true && !systemAsleep && !displaysAsleep && !sessionAway
        guard current != visible else { return }
        visible = current
        DispatchQueue.main.async { [weak self] in
            guard let self, self.visible == current else { return }
            self.changed(current)
        }
    }
}

private struct CardWindowProbe: NSViewRepresentable {
    @Binding var visible: Bool
    final class Probe: NSView {
        var output: Binding<Bool>?
        lazy var gate = CardVisibilityGate { [weak self] in self?.output?.wrappedValue = $0 }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            gate.observe(window)
            if output?.wrappedValue != gate.visible {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.output?.wrappedValue = self.gate.visible
                }
            }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Probe { let probe = Probe(); probe.output = $visible; return probe }
    func updateNSView(_ view: Probe, context: Context) { view.output = $visible }
}

/// Retains the caller's rate cap, fixed-time rendering and Reduce Motion behavior.
public struct CardAnimationSchedule {
    let interval: TimeInterval
    let paused: Bool
    public static func animation(minimumInterval: TimeInterval, paused: Bool = false) -> Self {
        Self(interval: minimumInterval, paused: paused)
    }
}
public struct CardAnimationFrame { public let date: Date }
public struct CardAnimationTimeline<Content: View>: View {
    private let schedule: CardAnimationSchedule
    private let content: (CardAnimationFrame) -> Content
    @State private var visible = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    public init(_ schedule: CardAnimationSchedule, @ViewBuilder content: @escaping (CardAnimationFrame) -> Content) {
        self.schedule = schedule
        self.content = content
    }
    public var body: some View {
        TimelineView(.animation(minimumInterval: schedule.interval, paused: schedule.paused || reduceMotion || !visible)) {
            content(CardAnimationFrame(date: $0.date))
        }
        .background(CardWindowProbe(visible: $visible).allowsHitTesting(false).accessibilityHidden(true))
    }
}

#if !UNIFIED_DESK
// Water bounds are shared with the Codex reaction overlay only while the desktop card can draw.
struct WaterGeometry: Equatable {
    let rect: CGRect
    let impact: Double
    static let query = Notification.Name(ToolboxWire.prefix + ".water.query.v2")
    static let reply = Notification.Name(ToolboxWire.prefix + ".water.reply.v2")
    static let files = ["local.homeatlas.HomeEnergy": "home-water.json", "local.homeatlas.MacVitals": "mac-water.json"]
    static func file(_ id: String) -> URL? {
        guard let name = files[id] else { return nil }
        return GridPreferences.folder.appendingPathComponent("status/" + name)
    }
    func fields(at now: TimeInterval) -> [String:Double] {
        ["x":rect.minX, "y":rect.minY, "width":rect.width, "height":rect.height, "updated":now, "lastImpact":impact]
    }
    static func parse(_ fields: [String:Double], now: TimeInterval) -> CGRect? {
        guard let stamp = fields["updated"], abs(now - stamp) < 3,
              let x = fields["x"], let y = fields["y"], let w = fields["width"], let h = fields["height"],
              abs(x) < 100000, abs(y) < 100000, w > 0, w <= 1000, h > 0, h <= 1000 else { return nil }
        return CGRect(x:x, y:y, width:w, height:h)
    }

}

@MainActor public final class CardWaterPublisher: NSObject {
    private let id: String
    private let sample: () -> (CGRect, Double)?
    private lazy var gate = CardVisibilityGate { [weak self] _ in self?.refresh() }
    private var last: WaterGeometry?
    private var legacyTimer: Timer?
    private var pending: DispatchWorkItem?
    private var legacy = false

    public init(id: String, sample: @escaping () -> (CGRect, Double)?) {
        self.id = id
        self.sample = sample
    }
    public func attach(_ window: NSWindow?) {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        NotificationCenter.default.removeObserver(self)
        workspace.removeObserver(self)
        distributed.removeObserver(self)
        gate.observe(window)
        guard let window else { refresh(); return }
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSWindow.didMoveNotification, object: window)
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(appsChanged), name: name, object: nil)
        }
        distributed.addObserver(self, selector: #selector(request), name: WaterGeometry.query, object: nil)
        appsChanged()
        refresh()
    }
    @objc private func moved() { refresh() }
    private var lastResponse: TimeInterval = -.infinity
    @objc private func request() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastResponse >= 0.20 else { return }
        lastResponse = now
        refresh(answer: true)
    }
    @objc private func appsChanged() {
        legacy = ToolboxWire.hasLegacyReader("local.homeatlas.CodexResets")
        updateLegacyTimer()
    }
    private func updateLegacyTimer() {
        guard legacy && last != nil else { legacyTimer?.invalidate(); legacyTimer = nil; return }
        guard legacyTimer == nil else { return }
        legacyTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            Task { @MainActor in self.writeSnapshot() }
        }
    }
    public func refresh(answer: Bool = false) {
        let next = gate.visible ? sample().map { WaterGeometry(rect: $0.0, impact: max(0,$0.1)) } : nil
        if next != last {
            last = next
            updateLegacyTimer()
            pending?.cancel()
            let item = DispatchWorkItem { [weak self] in self?.writeSnapshot() }
            pending = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.20, execute: item)
        } else if !answer || next == nil { return }
        var info: [String: Any] = ["pid": Int(ProcessInfo.processInfo.processIdentifier)]
        if let next { info["geometry"] = next.fields(at: Date().timeIntervalSince1970) }
        DistributedNotificationCenter.default().postNotificationName(WaterGeometry.reply, object: id, userInfo: info, deliverImmediately: true)
    }
    private func writeSnapshot() {
        guard let file = WaterGeometry.file(id) else { return }
        guard let last else { try? FileManager.default.removeItem(at: file); return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: last.fields(at: Date().timeIntervalSince1970)).write(to: file, options: .atomic)
        } catch { /* The disk snapshot is a fallback for legacy readers. */ }
    }
}

@MainActor public final class CardWaterCache: NSObject {
    public static let shared = CardWaterCache()
    private var entries: [String:(Int32, [String:Double])] = [:]
    private var lastRequest: TimeInterval = -.infinity

    private override init() {
        super.init()
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(receive), name: WaterGeometry.reply, object: nil)
    }
    @objc private func receive(_ note: Notification) {
        guard let id = note.object as? String, WaterGeometry.files[id] != nil,
              let pid = note.userInfo?["pid"] as? Int32, ToolboxWire.sender(id, pid: pid) else { return }
        if let fields = note.userInfo?["geometry"] as? [String:Double],
           WaterGeometry.parse(fields, now: Date().timeIntervalSince1970) != nil {
            entries[id] = (pid, fields)
        } else if entries[id]?.0 == pid { entries[id] = nil }
    }
    /// Called only during visible heart effects. Return true when a layout refresh is also due.
    public func requestIfNeeded() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastRequest >= 1 else { return false }
        lastRequest = now
        DistributedNotificationCenter.default().postNotificationName(WaterGeometry.query, object: nil, userInfo: nil, deliverImmediately: true)
        for (id, _) in WaterGeometry.files {
            guard ToolboxWire.hasLegacyReader(id),
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first,
                  let url = WaterGeometry.file(id),
                  let data = try? Data(contentsOf: url), data.count < 8192,
                  let fields = try? JSONSerialization.jsonObject(with: data) as? [String:Double],
                  WaterGeometry.parse(fields, now: Date().timeIntervalSince1970) != nil else { continue }
            entries[id] = (app.processIdentifier, fields)
        }
        return true
    }
    public func current(id: String) -> CGRect? {
        guard let (pid, fields) = entries[id],
              let rect = WaterGeometry.parse(fields, now: Date().timeIntervalSince1970),
              ToolboxWire.sender(id, pid: pid)
        else { return nil }
        return rect
    }
}
#endif
