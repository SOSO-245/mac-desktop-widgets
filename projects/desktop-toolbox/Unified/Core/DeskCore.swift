import AppKit
import SwiftUI
import Combine
import ToolboxKit

/// All mutable state exposed to a card stays on the AppKit thread.
@MainActor public final class DeskContext {
    public let id: String
    public let preview: Bool
    public let defaults: UserDefaults
    public weak var panel: NSPanel?
    public var size = "medium"
    public var pinned = false
    public var locked = false
    public var requestSize: (String) -> Void = { _ in }
    public var requestPin: () -> Void = {}
    public var requestDisable: () -> Void = {}
    public func togglePin() { requestPin() }
    public func resize(_ value: String) { requestSize(value) }
    public func disable() { requestDisable() }
    public var lightweight = true
    public var menuActive = false
    public var glass = true
    public var brightness = -45.0
    public var transparency = 20.0
    public var frame = CGRect.zero
    public var present: () -> Void = {}
    public var lockChanged: () -> Void = {}
    public var redraw: () -> Void = {}
    /// User-edited menu settings can refresh the summary without polling the service.
    public var menuChanged: () -> Void = {}
    public init(id: String, preview: Bool, defaults: UserDefaults) {
        self.id = id
        self.preview = preview
        self.defaults = defaults
    }
    public func showSettings() { present() }
    public func toggleLock() { locked.toggle(); lockChanged() }
    public func invalidate() { redraw() }
}

/// Only coarse states may be used by readiness checks. Never log card content.
public enum DeskCondition: String {
    case active, waiting, disconnected, needsAccess, needsSetup
}

/// Semantic roles retain the source measurement until the host selects a color.
public enum DeskMenuTone: String {
    case neutral, separator, normal, high, peak, codex, antigravity, power, mint

    public static func latency(_ milliseconds: Int?) -> Self {
        guard let milliseconds else { return .neutral }
        return milliseconds > 2000 ? .high : .normal
    }
}

public struct DeskMenuRun: Equatable {
    public let text: String
    public let tone: DeskMenuTone
    public init(_ text: String, _ tone: DeskMenuTone = .neutral) {
        self.text = text
        self.tone = tone
    }
}

@MainActor public final class DeskCard {
    public var condition: () -> DeskCondition = { .active }
    public init() {}
    public var view: () -> AnyView = { AnyView(EmptyView()) }
    public var settings: () -> AnyView = { AnyView(EmptyView()) }
    public var start: () -> Void = {}
    public var stop: () -> Void = {}
    public var update: () -> Void = {}
    public var moved: () -> Void = {}
    public var refresh: () -> Void = {}
    public var status: () -> String = { "" }
    public private(set) var menuRuns: (() -> [DeskMenuRun])?
    public func setMenuRuns(_ build: @escaping () -> [DeskMenuRun]) {
        menuRuns = build
        status = { build().map(\.text).joined() }
    }
    public var visibility: (Bool) -> Void = { _ in }
    public var smallWidth: () -> Double = { 164 }
}

public struct DeskWeather: Equatable {
    public let temperature, humidity, pm25: Double?
    public let symbol, condition: String
    public let checkedAt: Double
    public let timezone: String
    public init(temperature: Double?, humidity: Double?, pm25: Double?, symbol: String, condition: String, checkedAt: Double, timezone: String) {
        self.temperature = temperature
        self.humidity = humidity
        self.pm25 = pm25
        self.symbol = symbol
        self.condition = condition
        self.checkedAt = checkedAt
        self.timezone = timezone
    }
}

@MainActor public final class DeskSignals: ObservableObject {
    public static let shared = DeskSignals()
    @Published public var homeWeather: DeskWeather?
    @Published public var duckWeather: DeskWeather?
    @Published public var birthdayUntil: Date?
    @Published public var frames = [String: CGRect]()
    public var water = [String: CGRect]()
    public let impacts = PassthroughSubject<CGPoint, Never>()
    public func remove(_ id: String) {
        frames.removeValue(forKey: id)
        water.removeValue(forKey: id)
        if id == "local.homeatlas.HomeEnergy" { homeWeather = nil }
        if id == "local.homeatlas.LunarCalendar" { duckWeather = nil; birthdayUntil = nil }
    }
}

/// Window lifecycle notifications replace periodic water-position requests.
@MainActor public final class DeskWaterPublisher: NSObject {
    private let id: String
    private let read: () -> (CGRect, Double)?
    private lazy var gate = CardVisibilityGate { [weak self] _ in self?.refresh() }
    public init(id: String, _ read: @escaping () -> (CGRect, Double)?) {
        self.id = id
        self.read = read
    }
    public func attach(_ window: NSWindow?) {
        NotificationCenter.default.removeObserver(self)
        gate.observe(window)
        if let window {
            for event in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(updateBounds), name: event, object: window)
            }
        }
        refresh()
    }
    @objc private func updateBounds() { refresh() }
    public func refresh() {
        let rect = gate.visible ? read()?.0 : nil
        if let rect, rect.width > 0, rect.height > 0, rect.width < 1500, rect.height < 1500 {
            DeskSignals.shared.water[id] = rect
        } else {
            DeskSignals.shared.water.removeValue(forKey: id)
        }
    }
}

private enum EconomyKey: EnvironmentKey { static let defaultValue = true }
private enum PreviewKey: EnvironmentKey { static let defaultValue = false }
public extension EnvironmentValues {
    var deskPreview: Bool {
        get { self[PreviewKey.self] }
        set { self[PreviewKey.self] = newValue }
    }
    var deskEconomy: Bool {
        get { self[EconomyKey.self] }
        set { self[EconomyKey.self] = newValue }
    }
}

/// Only short interactions and special water effects need a Canvas timeline.
public struct DeskSchedule {
    let interval: Double
    let paused: Bool
    private let water: Bool
    public static func animation(minimumInterval: Double, paused: Bool = false) -> Self {
        Self(interval: minimumInterval, paused: paused, water: false)
    }
    public static func water(paused: Bool) -> Self {
        Self(interval: 1/30.0, paused: paused, water: true)
    }
    public func drawingInterval(economy: Bool) -> Double? {
        guard !paused, !economy || water else { return nil }
        return water ? interval : max(interval, 1/15.0)
    }
}
public struct DeskFrame { public let date: Date }
public struct DeskAnimationTimeline<Content: View>: View {
    @Environment(\.deskEconomy) private var economy
    let schedule: DeskSchedule
    let builder: (DeskFrame) -> Content
    public init(_ schedule: DeskSchedule, @ViewBuilder content: @escaping (DeskFrame) -> Content) {
        self.schedule = schedule
        self.builder = content
    }
    public var body: some View {
        if let interval = schedule.drawingInterval(economy: economy) {
            ToolboxKit.CardAnimationTimeline(.animation(minimumInterval: interval)) { tick in
                builder(DeskFrame(date: tick.date))
            }
        } else {
            builder(DeskFrame(date: Date()))
        }
    }
}

/// Pure drawing coordinates. Neither the meter nor the water gradient uses this offset.
public enum DeskWaterMotion {
    public static func swim(anchor: Double, previousAnchor: Double, width: Double, time: Double,
                            reversed: Bool) -> (position: Double, facing: Double) {
        guard width > 40, width.isFinite, time.isFinite, anchor.isFinite, previousAnchor.isFinite else {
            return (0.5, 1)
        }
        let radius = min(10, width * 0.055)
        func x(_ ratio: Double, _ t: Double) -> Double {
            let center = min(width - 20, max(20, ratio * width))
            // Move both turning points inwards near a wall. Clamping a sine directly
            // would leave the duck pinned to the edge for half of each cycle.
            let left = max(20, center - radius), right = min(width - 20, center + radius)
            let phase = t * (2 * .pi / 6.4) + (reversed ? .pi : 0)
            return (left + right + (right - left) * sin(phase)) / 2
        }
        let current = x(anchor, time)
        return (current / width, current >= x(previousAnchor, time - lookback) ? 1 : -1)
    }
    public static let lookback = 1/15.0

    /// A short, expanding wake with a smooth falloff, confined to the top wave.
    public static func ripple(distance: Double, time: Double) -> Double {
        let d = abs(distance)
        guard d < 28, time != 0 else { return 0 }
        let envelope = 1 - d * d / (28 * 28)
        return 0.8 * envelope * envelope * sin(d * 0.44 - time * 4.2)
    }
}
