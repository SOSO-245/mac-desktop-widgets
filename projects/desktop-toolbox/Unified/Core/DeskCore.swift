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
public extension EnvironmentValues {
    var deskEconomy: Bool {
        get { self[EconomyKey.self] }
        set { self[EconomyKey.self] = newValue }
    }
}

/// In economy mode do not create a periodic animation schedule at all.
/// Host model changes (new data or user actions) still update the drawing.
public struct DeskSchedule {
    let interval: Double
    let paused: Bool
    public static func animation(minimumInterval: Double, paused: Bool = false) -> Self {
        Self(interval: minimumInterval, paused: paused)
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
        if economy || schedule.paused {
            builder(DeskFrame(date: Date()))
        } else {
            ToolboxKit.CardAnimationTimeline(.animation(minimumInterval: max(schedule.interval, 1/15.0))) { tick in
                builder(DeskFrame(date: tick.date))
            }
        }
    }
}
