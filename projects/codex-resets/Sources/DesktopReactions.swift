import AppKit
import SwiftUI
#if canImport(ToolboxKit)
import ToolboxKit
// Short bursts run at 30 fps in either mode. ToolboxKit gates occlusion and Reduce Motion.
private typealias HeartTimeline = ToolboxKit.CardAnimationTimeline
#else
// WidgetKit and stand-alone render tests do not link the desktop package.
private typealias HeartTimeline = TimelineView
#endif
import Combine

/// Resolves the badge icon in its own card coordinates, including resized layouts.
struct DesktopReactionOrigin: View {
    var origin: Anchor<CGRect>?
    var report: (CGPoint) -> Void
    var body: some View {
        GeometryReader { proxy in
            if let origin {
                let rect = proxy[origin], point = CGPoint(x: rect.midX, y: rect.midY)
                Color.clear.onAppear { report(point) }.onChange(of: point) { _, value in report(value) }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

final class ReactionOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct DesktopReactionCanvas: View {
    @ObservedObject var feed: LiveReactions
    var source: CGRect
    var target: CGRect?
    var origin: CGPoint
    var fixedTime: Date? = nil

    private func heartColor(for platform: ResetPlatform) -> Color {
        platform == .codex
            ? Color(red: 1.0, green: 0.35, blue: 0.64)
            : Color(red: 0.18, green: 0.80, blue: 1.0)
    }

    private func boltColor(for platform: ResetPlatform) -> Color {
        platform == .codex
            ? Color(red: 1.0, green: 0.83, blue: 0.36)
            : Color(red: 0.42, green: 0.93, blue: 1.0)
    }

    var body: some View {
        HeartTimeline(.animation(minimumInterval: 1.0 / 30, paused: fixedTime != nil)) { timeline in
            Canvas { context, _ in
                var allowed = Path(roundedRect: source, cornerRadius: 28)
                if let target = ReactionCrossing.validTarget(target, source: source) {
                    allowed.addRoundedRect(in: target, cornerSize: CGSize(width: 28, height: 28))
                    let gap = CGRect(
                        x: target.maxX - 1,
                        y: max(source.minY, target.minY) + 20,
                        width: source.minX - target.maxX + 2,
                        height: max(0, min(source.maxY, target.maxY) - max(source.minY, target.minY) - 40)
                    )
                    allowed.addRect(gap)
                }
                context.clip(to: allowed)
                for heart in feed.hearts {
                    let age = max(0, (fixedTime ?? timeline.date).timeIntervalSince(heart.born))
                    if let target,
                       let entry = ReactionCrossing.entry(origin: origin, drift: heart.drift, rise: heart.rise, source: source, target: target),
                       age >= entry.seconds {
                        let burst = (age - entry.seconds) / 0.95
                        guard burst < 1 else { continue }
                        // Stable random directions belong to the original heart, not each frame.
                        for branch in 0..<2 {
                            let angle = heart.burstAngle + (branch == 0 ? 0 : heart.burstSpread)
                            let travel = 1 - pow(1 - burst, 2)
                            let point = ReactionCrossing.burstPoint(
                                entry: entry.point,
                                target: target,
                                angle: angle,
                                distance: heart.burstDistance,
                                progress: burst,
                                padding: heart.size * 0.65 + 3
                            )
                            var bolt = context
                            bolt.clip(to: Path(roundedRect: target, cornerRadius: 28))
                            bolt.opacity = 0.9 * pow(1 - burst, 1.2)
                            bolt.translateBy(x: point.x, y: point.y)
                            bolt.rotate(by: .degrees(heart.tilt * travel * (branch == 0 ? 1 : -1)))
                            let icon = Text(Image(systemName: "bolt.fill"))
                                .font(.system(size: heart.size * 0.78, weight: .semibold))
                                .foregroundColor(boltColor(for: heart.platform))
                            bolt.draw(bolt.resolve(icon), at: .zero)
                        }
                        continue
                    }
                    let t = min(1, age / 1.9)
                    guard t < 1 else { continue }
                    let travel = 1 - pow(1 - t, 2)
                    let point = CGPoint(x: origin.x + heart.drift * travel, y: origin.y - heart.rise * travel)
                    guard let symbol = ReactionCrossing.symbol(at: point, drift: heart.drift, source: source, target: target) else { continue }
                    let isBolt = symbol == .bolt
                    let color = isBolt ? boltColor(for: heart.platform) : heartColor(for: heart.platform)
                    let icon = Text(Image(systemName: isBolt ? "bolt.fill" : "heart.fill"))
                        .font(.system(size: heart.size, weight: .semibold))
                        .foregroundColor(color)
                    var particle = context
                    particle.opacity = 0.95 * (1 - t)
                    particle.translateBy(x: point.x, y: point.y)
                    particle.rotate(by: .degrees(heart.tilt * travel))
                    let scale = 0.6 + 0.6 * travel
                    particle.scaleBy(x: scale, y: scale)
                    particle.draw(particle.resolve(icon), at: .zero)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// A passive transparent layer above our desktop cards. No global input hooks,
/// screen capture, foreign-window manipulation, HA data or extra network requests.
#if !REACTION_RENDER_TEST && canImport(ToolboxKit)
@MainActor final class DesktopReactionOverlay {
    private let feeds: [LiveReactions]
    private let displayFeed = LiveReactions(platform: .codex, demo: false)
    private var subscriptions: [AnyCancellable] = []
    private var panel: ReactionOverlayPanel?
    private var host: NSHostingView<DesktopReactionCanvas>?
    private var origin: CGPoint?
    private var active = false
    private var timer: Timer?
    private var latest: [ReactionHeart] = []
    private var hitBranches: Set<String> = []
    private var lastImpactCheck = Date()
    private lazy var visibility = CardVisibilityGate { [weak self] _ in self?.update() }
    private var targetWater: CGRect?

    private func impacts(source: CGRect, target: CGRect?, area: CGRect, origin: CGPoint) {
        let now = Date(); defer { lastImpactCheck = now }
        let alive = Set(latest.flatMap { [$0.id.uuidString + "-0", $0.id.uuidString + "-1"] })
        hitBranches.formIntersection(alive)
        guard let target, let surface = targetWater else { return }
        let water = CGRect(x: surface.minX - area.minX, y: area.maxY - surface.maxY,
                           width: surface.width, height: surface.height)
        guard target.contains(water) else { return }
        for heart in latest {
            guard let entry = ReactionCrossing.entry(origin: origin, drift: heart.drift, rise: heart.rise, source: source, target: target) else { continue }
            let age = now.timeIntervalSince(heart.born) - entry.seconds
            guard age >= 0, age <= 1.2 else { continue }
            let oldAge = max(0, lastImpactCheck.timeIntervalSince(heart.born) - entry.seconds)
            for branch in 0..<2 {
                let id = heart.id.uuidString + "-" + String(branch)
                guard !hitBranches.contains(id) else { continue }
                let angle = heart.burstAngle + (branch == 0 ? 0 : heart.burstSpread)
                let from = ReactionCrossing.burstPoint(entry: entry.point, target: target, angle: angle, distance: heart.burstDistance, progress: min(1, oldAge / 0.95), padding: heart.size * 0.65 + 3)
                let to = ReactionCrossing.burstPoint(entry: entry.point, target: target, angle: angle, distance: heart.burstDistance, progress: min(1, age / 0.95), padding: heart.size * 0.65 + 3)
                if let point = ReactionCrossing.waterImpact(from: from, to: to, water: water, radius: heart.size * 0.39) {
                    hitBranches.insert(id)
                    #if UNIFIED_DESK
                    DeskSignals.shared.impacts.send(CGPoint(x: point.x + area.minX, y: area.maxY - point.y))
                    #else
                    DistributedNotificationCenter.default().postNotificationName(
                        Notification.Name("local.homeatlas.duck.impact.v1"),
                        object: nil,
                        userInfo: ["x": point.x + area.minX, "y": area.maxY - point.y, "time": now.timeIntervalSince1970],
                        deliverImmediately: true
                    )
                    #endif
                }
            }
        }
    }

    convenience init(feed: LiveReactions) {
        self.init(feeds: [feed])
    }

    init(feeds: [LiveReactions]) {
        self.feeds = feeds
        for feed in feeds {
            subscriptions.append(feed.$hearts.sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.syncHearts()
                }
            })
        }
    }

    private func syncHearts() {
        let merged = feeds.flatMap(\.hearts)
        latest = merged
        displayFeed.hearts = merged
        update()
    }

    func setOrigin(_ point: CGPoint) {
        guard point.x.isFinite, point.y.isFinite, origin != point else { return }
        origin = point
        update()
    }

    func setActive(_ enabled: Bool) {
        active = enabled
        update()
    }

    private func waterTargetFrame(source: NSRect, screen: NSScreen) -> NSRect? {
        targetWater = nil
        #if UNIFIED_DESK
        let water = DeskSignals.shared.water
        let frames = DeskSignals.shared.frames.filter { key, frame in
            guard let surface = water[key] else { return false }
            return screen.frame.contains(frame) && frame.contains(surface)
        }
        #else
        let cache = CardWaterCache.shared
        if cache.requestIfNeeded() { ToolboxPresenceCache.shared.request() }
        var frames: [String: CGRect] = [:]
        var water: [String: CGRect] = [:]
        for id in ["local.homeatlas.HomeEnergy", "local.homeatlas.MacVitals"] {
            guard let surface = cache.current(id: id),
                  let presence = ToolboxPresenceCache.shared.fresh(id: id, maxAge: 5),
                  presence.id == id, presence.visible, presence.frame.valid,
                  screen.frame.contains(presence.frame.rect), presence.frame.rect.contains(surface) else { continue }
            frames[id] = presence.frame.rect
            water[id] = surface
        }
        #endif
        guard let id = ReactionCrossing.nearestTarget(frames, source: source) else { return nil }
        targetWater = water[id]
        return frames[id]
    }

    #if UNIFIED_DESK
    weak var sourcePanel: NSPanel?
    func shutdown() {
        subscriptions.removeAll()
        setActive(false)
        visibility.observe(nil)
    }
    private func releasePanel() {
        panel?.contentView = nil
        host = nil
        panel?.close()
        panel = nil
    }
    #endif
    private func update() {
        #if !UNIFIED_DESK
        let sourcePanel = ToolboxBridge.shared.panel
        #endif
        visibility.observe(sourcePanel)
        guard active, !latest.isEmpty, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let sourceWindow = sourcePanel, visibility.visible,
              let screen = sourceWindow.screen, let origin else {
            panel?.orderOut(nil)
            timer?.invalidate()
            timer = nil
            #if UNIFIED_DESK
            releasePanel()
            #endif
            return
        }
        let source = sourceWindow.frame, target = waterTargetFrame(source: source, screen: screen)
        let area = source.union(target ?? source).intersection(screen.frame)
        guard area.width > 0, area.height > 0 else { return }
        func converted(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX - area.minX, y: area.maxY - rect.maxY, width: rect.width, height: rect.height) }
        let localOrigin = CGPoint(x: source.minX - area.minX + origin.x, y: area.maxY - source.maxY + origin.y)
        impacts(source: converted(source), target: target.map(converted), area: area, origin: localOrigin)
        let view = DesktopReactionCanvas(feed: displayFeed, source: converted(source), target: target.map(converted), origin: localOrigin)
        if panel == nil {
            let p = ReactionOverlayPanel(contentRect: area, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false; p.ignoresMouseEvents = true
            p.isReleasedWhenClosed = false; p.hidesOnDeactivate = false; p.isExcludedFromWindowsMenu = true
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
            p.identifier = NSUserInterfaceItemIdentifier("CodexReactionOverlay")
            let h = NSHostingView(rootView: view); p.contentView = h; panel = p; host = h
        }
        panel?.level = sourceWindow.level
        if panel?.frame != area { panel?.setFrame(area, display: false) }
        if let old = host?.rootView, old.source != view.source || old.target != view.target || old.origin != view.origin {
            host?.rootView = view
        }
        if panel?.isVisible != true { panel?.orderFrontRegardless() }
        if timer == nil {
            timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.update() }
            }
            RunLoop.main.add(timer!, forMode: .common)
        }
    }
}
#endif
