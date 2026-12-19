import AppKit
import SwiftUI
import Combine
import DeskCore

@MainActor public func makeCard(_ context: DeskContext) -> DeskCard {
    let home = HostedHome(context: context)
    let card = DeskCard()
    card.view = { AnyView(HomeSurface(home: home).defaultAppStorage(context.defaults)) }
    card.settings = { AnyView(HomeOptions(home: home).defaultAppStorage(context.defaults)) }
    card.start = { home.start() }
    card.stop = { home.stop() }
    card.refresh = { home.refresh() }
    card.setMenuRuns {
        let snapshot = home.store.snapshot
        let now = Date()
        let tone: DeskMenuTone
        switch snapshot.menuPowerTone(at: now) {
        case .green: tone = .normal
        case .pink: tone = .high
        case .purple: tone = .peak
        case .unavailable: tone = .neutral
        }
        return [DeskMenuRun(snapshot.menuPower(at: now), tone)]
    }
    card.update = { home.updateSampling() }
    card.visibility = { home.setVisible($0) }
    card.condition = {
        if home.store.checkingAccess { return .waiting }
        if home.store.savedAddress == nil { return .needsSetup }
        if !home.store.accessMessage.isEmpty { return .needsAccess }
        return home.store.snapshot.connectionIssue == nil ? .active : .disconnected
    }
    return card
}

@MainActor private final class HostedHome: ObservableObject {
    let context: DeskContext
    let store: EnergyStore
    private var window: NSWindow?
    private var subscription: AnyCancellable?
    private var visible = false
    private var overviewVisible = false
    private var windowObservers = Set<AnyCancellable>()
    @Published private(set) var snapshot: Snapshot

    init(context: DeskContext) {
        self.context = context
        store = EnergyStore(preview: context.preview)
        snapshot = store.snapshot
    }

    func start() {
        guard !context.preview, subscription == nil else { return }
        subscription = store.$snapshot.sink { [weak self] value in
            guard let self, self.visible else { return }
            self.snapshot = value
        }
        store.start()
        updateSampling()
    }

    func updateSampling() {
        guard subscription != nil else { return }
        let interval: TimeInterval?
        if visible || overviewVisible { interval = context.lightweight ? 3 : 1 }
        else if context.menuActive { interval = context.lightweight ? 6 : 1 }
        else { interval = nil }
        store.configureSampling(power: interval)
    }

    func setVisible(_ flag: Bool) {
        guard visible != flag else { return }
        visible = flag
        updateSampling()
        if flag { snapshot = store.snapshot }
        else { DeskSignals.shared.water.removeValue(forKey: context.id) }
    }

    func stop() {
        subscription?.cancel()
        subscription = nil
        windowObservers.removeAll()
        window?.close()
        window?.contentView = nil
        window = nil
        if !context.preview { store.stop() }
    }

    func refresh() {
        guard !context.preview else { return }
        Task { [weak self] in await self?.store.refresh(force: true) }
    }

    func website() {
        guard !context.preview else { return }
        guard store.savedAddress != nil else { context.showSettings(); return }
        do {
            let url = try store.activeSettings.baseURL()
            if !NSWorkspace.shared.open(url) { store.message = "请检查默认浏览器设置。" }
        } catch { store.message = error.localizedDescription }
    }

    func overview() {
        guard !context.preview else { return }
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 790),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "家庭概览"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.minSize = NSSize(width: 720, height: 480)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: OverviewWindowView(store: store, showSettings: { [weak self] in
                self?.context.showSettings()
            }, openWebsite: { [weak self] in self?.website() }).defaultAppStorage(context.defaults))
            w.center()
            w.setFrameAutosaveName("Toolbox.HomeAtlasOverview")
            window = w
            NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: w)
                .sink { [weak self, weak w] _ in
                    guard let self else { return }
                    self.overviewVisible = w?.occlusionState.contains(.visible) == true
                    self.updateSampling()
                }.store(in: &windowObservers)
            NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: w)
                .sink { [weak self, weak w] _ in
                    guard let self else { return }
                    self.overviewVisible = false
                    self.updateSampling()
                    self.windowObservers.removeAll()
                    w?.contentView = nil
                    self.window = nil
                }.store(in: &windowObservers)
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct HomeSurface: View {
    @ObservedObject var home: HostedHome
    @AppStorage("desktopCard.skin") private var skin = "animated"
    @AppStorage("desktopCard.character") private var character = "duck"
    @AppStorage("powerArc.enabled") private var animate = true

    var body: some View {
        let context = home.context
        let size: CardSize = context.size == "small" ? .small : context.size == "large" ? .large : .medium
        let controls = HStack(spacing: 6) {
            Button(action: home.refresh) { Image(systemName: "arrow.clockwise") }.help("立即刷新")
            Button(action: context.toggleLock) { Image(systemName: context.locked ? "lock.fill" : "lock.open") }
                .foregroundStyle(context.locked ? Color.cyan : .mint)
                .help(context.locked ? "解锁位置" : "锁定位置")
        }.font(.system(size: 10)).buttonStyle(.plain).focusEffectDisabled()
        EnergyCard(waterTheme: skin == "native" ? "native" : character,
                   menuSurface: context.glass, interactiveWater: true, animatePower: animate,
                   snapshot: home.snapshot, size: size, refresh: AnyView(controls),
                   managementURL: URL(string: "homeenergy://settings"),
                   websiteURL: URL(string: "homeenergy://website"), overviewURL: URL(string: "homeenergy://overview"))
            .background { if !context.glass { EnergyBackground() } }
            .environment(\.openURL, OpenURLAction { url in
                guard !context.preview, url.scheme == "homeenergy" else { return .discarded }
                switch url.host {
                case "settings": context.showSettings()
                case "website": home.website()
                case "overview": home.overview()
                default: return .discarded
                }
                return .handled
            })
            .preferredColorScheme(.dark)
    }
}

private struct HomeOptions: View {
    let home: HostedHome
    @AppStorage("desktopCard.skin") private var skin = "animated"
    @AppStorage("desktopCard.character") private var character = "duck"
    @AppStorage("powerArc.enabled") private var animate = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button("打开家庭概览", action: home.overview)
                Button("打开 HA 网页", action: home.website)
            }
            Picker("卡片皮肤", selection: $skin) {
                Text("原生仪表").tag("native")
                Text("动画皮肤").tag("animated")
            }.pickerStyle(.segmented)
            if skin == "animated" {
                Picker("动画角色", selection: $character) {
                    Text("小黄鸭").tag("duck")
                    Text("白天鹅").tag("swan")
                }.pickerStyle(.segmented)
                Toggle("水面动画", isOn: $animate)
                if home.context.lightweight {
                    Text("开启水面动画后，角色会在读数附近游动。仅在卡片可见时播放，游动和水波不增加采集频率。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Divider()
            if home.context.preview {
                Text("预览模式不加载 HA 配置、钥匙串或家庭实体。")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                SettingsView(store: home.store)
            }
        }.disabled(home.context.preview)
    }
}
