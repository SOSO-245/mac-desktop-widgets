import SwiftUI
import AppKit

@MainActor private final class ResetService {
    let context: DeskContext
    let model: ResetViewModel
    let first: LiveReactions
    let second: LiveReactions
    private var live = false
    private var visible = false
    private var maintenance: Task<Void, Never>?
    private var manual: Task<Void, Never>?
    private var overlay: DesktopReactionOverlay?
    private var origin: CGPoint?
    private var motionObserver: NSObjectProtocol?
    init(_ context: DeskContext) {
        self.context = context
        model = ResetViewModel(defaults: context.defaults, lightweight: context.lightweight)
        model.preview = context.preview
        first = LiveReactions(platform: .codex, demo: context.preview)
        second = LiveReactions(platform: .antigravity, demo: context.preview)
        if context.preview {
            model.codexSnapshot = .sample(for: .codex)
            model.antigravitySnapshot = .sample(for: .antigravity)
        }
        model.onPlatformChanged = { [weak self] in self?.update() }
        model.onEffectsChanged = { [weak self] in self?.update() }
    }
    func open() {
        live = true
        guard !context.preview else { return }
        motionObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.update() }
        }
        update()
        maintenance = Task { [weak self] in
            while !Task.isCancelled {
                guard let model = self?.model else { return }
                await model.refresh()
                do { try await Task.sleep(for: .seconds(60), tolerance: .seconds(4)) }
                catch { break }
            }
        }
    }
    func close() {
        live = false
        if let motionObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(motionObserver)
            self.motionObserver = nil
        }
        maintenance?.cancel()
        manual?.cancel()
        model.stop()
        model.onPlatformChanged = nil
        model.onEffectsChanged = nil
        first.shutdown()
        second.shutdown()
        overlay?.shutdown()
        overlay = nil
    }
    func refresh() {
        guard live, !context.preview, !model.refreshing else { return }
        manual = Task { [weak self] in await self?.model.refresh(force: true) }
    }
    func changeVisibility(_ shown: Bool) {
        visible = shown
        update()
    }
    func update() {
        model.followMode(context.lightweight)
        let watching = visible && live && !context.preview && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let local = model.effects.contains(.local)
        let remote = model.effects.contains(.remote)
        let animate = watching && (local || remote)
        if animate && overlay == nil {
            overlay = DesktopReactionOverlay(feeds: [first, second])
            overlay?.sourcePanel = context.panel
            if let origin { overlay?.setOrigin(origin) }
        }
        if !animate {
            overlay?.shutdown()
            overlay = nil
        }
        first.configure(visible: watching && model.selectedPlatform == .codex, local: local, remote: remote)
        second.configure(visible: watching && model.selectedPlatform == .antigravity, local: local, remote: remote)
        overlay?.setActive(animate)
    }
    var view: AnyView {
        let controls = AnyView(HStack(spacing: 6) {
            Button { [weak self] in self?.refresh() } label: { Image(systemName:"arrow.clockwise") }
            Button { [weak self] in self?.context.toggleLock() } label: {
                Image(systemName: context.locked ? "lock.fill" : "lock.open")
            }
        }.buttonStyle(.plain).font(.system(size: 10)))
        return AnyView(LiveResetCardContainer(
            store: model, codexReactions: first, antigravityReactions: second,
            size: context.size == "small" ? .small : context.size == "large" ? .large : .medium,
            menuSurface: context.glass, desktopSurface: true, refreshControls: controls,
            onPlatformChange: { [weak self] in self?.model.selectPlatform($0) },
            reportOrigin: { [weak self] point in
                self?.origin = point
                self?.overlay?.setOrigin(point)
            }
        ))
    }
}

@MainActor public func makeCard(_ context: DeskContext) -> DeskCard {
    let service = ResetService(context)
    let card = DeskCard()
    card.view = { service.view }
    card.settings = { AnyView(ResetManagerView(store: service.model)) }
    card.start = service.open
    card.stop = service.close
    card.visibility = service.changeVisibility
    card.refresh = service.refresh
    card.update = service.update
    card.setMenuRuns {
        let m = service.model
        let display = ResetMenuDisplay.makeCrossPlatformAware(
            viewing: m.selectedPlatform, codex: m.codexSnapshot, antigravity: m.antigravitySnapshot,
            now: Date(), acknowledged: m.acknowledgedKeys
        )
        return display.segments.map { segment in
            let tone: DeskMenuTone
            switch segment.tone {
            case .green: tone = .normal
            case .pink: tone = .codex
            case .cyan: tone = .antigravity
            case .neutral: tone = segment.text == " · " ? .separator : .neutral
            }
            return DeskMenuRun(segment.text, tone)
        }
    }
    card.condition = {
        let store = service.model
        let snapshot = store.selectedPlatform == .codex ? store.codexSnapshot : store.antigravitySnapshot
        if store.refreshing { return .waiting }
        return snapshot.issue == nil ? .active : .disconnected
    }
    return card
}
