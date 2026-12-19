import AppKit
import Combine
import DeskCore
import SwiftUI

@MainActor
public func makeCard(_ context: DeskContext) -> DeskCard {
    let module = NikkiModule(context)
    let card = DeskCard()
    card.smallWidth = { 220 }
    card.view = { AnyView(NikkiSurface(module: module, sites: module.sites).disabled(context.preview)) }
    card.settings = {
        AnyView(NikkiSettings(module: module, monitor: module.monitor)
            .disabled(context.preview))
    }
    card.start = { module.start() }
    card.stop = { module.stop() }
    card.refresh = { module.refresh() }
    card.visibility = { module.setVisible($0) }
    card.update = { module.updateActivity() }
    card.setMenuRuns { module.menuRuns }
    card.condition = {
        if module.monitor.needsAccess { return .needsAccess }
        return module.monitor.snapshot.isConnected ? .active : .disconnected
    }
    return card
}

@MainActor
private final class NikkiModule: ObservableObject {
    let context: DeskContext
    let monitor: MonitorCoordinator
    let sites = SiteLatencyMonitor()
    @Published private(set) var display = MonitorSnapshot()
    @Published private(set) var menuSite: String
    private var subscription: AnyCancellable?
    private let nodes = NikkiNodePicker()
    private var visible = true
    private var running = false
    private var suspension: Task<Void, Never>?
    private var resting = false
    var size: CardSize { CardSize(rawValue: context.size) ?? .medium }

    init(_ context: DeskContext) {
        self.context = context
        let profiles = context.preview ? ConnectionProfiles() : ConnectionProfiles.load(context.defaults)
        monitor = MonitorCoordinator(profiles: profiles, refreshDefaults: context.defaults)
        let stored = context.defaults.string(forKey: "menuLatencySite")
        menuSite = ProbeSite.all.first { $0.id == stored }?.id ?? "Google"
    }

    func start() {
        guard !running, !context.preview else { return }
        running = true
        sites.monitor = monitor
        // Several fields change in a single traffic sample. Deliver one redraw per burst.
        subscription = monitor.$snapshot
            .throttle(for: .milliseconds(100), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] value in
                guard let self, self.running else { return }
                if self.visible { self.display = value }
                self.configureSites()
            }
        updateActivity()
        monitor.start()
        configureSites()
    }

    func stop() {
        running = false
        suspension?.cancel()
        suspension = nil
        resting = false
        subscription?.cancel()
        subscription = nil
        closeNodes()
        sites.stop()
        sites.monitor = nil
        monitor.stop()
    }

    func setVisible(_ value: Bool) {
        visible = value
        if visible { display = monitor.snapshot }
        updateActivity()
    }

    func updateActivity() {
        guard running else { return }
        if visible || !context.lightweight {
            suspension?.cancel()
            suspension = nil
            resting = false
        } else if !resting && suspension == nil {
            // Ignore brief occlusions and transitions between Spaces.
            suspension = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                guard let self, self.running, !self.visible, self.context.lightweight else { return }
                self.suspension = nil
                self.resting = true
                self.updateActivity()
            }
        }
        monitor.setActivity(lightweight: context.lightweight, resting: resting)
        configureSites()
    }

    func configureSites() {
        guard running else { return }
        let large = visible && size == .large
        sites.configure(large: large, menuSite: menuSite, snapshot: monitor.snapshot,
                        lightweight: context.lightweight, resting: resting, menuActive: context.menuActive)
    }

    func chooseSite(_ site: String) {
        guard running, ProbeSite.all.contains(where: { $0.id == site }) else { return }
        menuSite = site
        context.defaults.set(site, forKey: "menuLatencySite")
        configureSites()
    }

    func refresh() {
        guard running else { return }
        monitor.refresh()
        sites.refresh()
    }

    var menuRuns: [DeskMenuRun] {
        if context.preview { return [DeskMenuRun("预览")] }
        guard monitor.snapshot.isConnected else { return [DeskMenuRun(monitor.snapshot.connectionState)] }
        let ms = sites.readings[menuSite]?.milliseconds
        var runs = [
            DeskMenuRun(monitor.source.title),
            DeskMenuRun(" · ", .separator),
            DeskMenuRun(menuSite + " "),
            DeskMenuRun(ms.map { "\($0) ms" } ?? "—", .latency(ms))
        ]
        if resting && ms != nil { runs.append(DeskMenuRun("（上次）")) }
        return runs
    }

    func switchSource() {
        guard running else { return }
        closeNodes()
        monitor.selectSource(monitor.source == .nikki ? .metacubexd : .nikki)
        if monitor.settings.endpoint.isEmpty { context.showSettings() }
    }

    func closeNodes() { nodes.close() }

    func showNodes() {
        guard running else { return }
        nodes.show(monitor: monitor)
    }

    func openDashboard() {
        guard running else { return }
        if let url = try? ConnectionProfiles.dashboardURL(monitor.dashboard) {
            NSWorkspace.shared.open(url)
        } else if let endpoint = try? ConnectionSettings.normalized(monitor.settings.endpoint),
                  let url = URL(string: endpoint + "/ui/") {
            NSWorkspace.shared.open(url)
        } else { context.showSettings() }
    }
}

@MainActor
private struct NikkiSurface: View {
    @ObservedObject var module: NikkiModule
    @ObservedObject var sites: SiteLatencyMonitor
    var body: some View {
        let context = module.context
        NikkiCard(menuSurface: context.glass, size: module.size, siteReadings: sites.readings,
                  siteRoute: sites.routeLabel, onSize: { context.resize($0.rawValue) },
                  menuSite: module.menuSite, onMenuSite: module.chooseSite, onSiteRefresh: { sites.refresh(siteID: $0) },
                  snapshot: module.display, alwaysOnTop: context.pinned, positionLocked: context.locked,
                  onOpen: module.openDashboard, onSwitch: module.switchSource,
                  onSettings: context.showSettings, onMenuSettings: context.showSettings,
                  onRefresh: module.refresh, onToggleTop: context.togglePin,
                  onToggleLock: context.toggleLock, onQuit: context.disable,
                  sourceTitle: module.monitor.source.title, onSwitchNodes: module.showNodes,
                  onTrafficScope: module.monitor.setTrafficScope, onAppearance: context.showSettings)
    }
}

@MainActor
private struct NikkiSettings: View {
    @ObservedObject var module: NikkiModule
    @ObservedObject var monitor: MonitorCoordinator
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ConnectionView(monitor: monitor)
                .onChange(of: monitor.source) { _, _ in module.closeNodes() }
            Picker("网速统计", selection: Binding(get: { monitor.snapshot.trafficScope }, set: { monitor.setTrafficScope($0) })) {
                ForEach(TrafficScope.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Text(monitor.snapshot.trafficHint).font(.callout).foregroundStyle(.secondary)
            Text("曲线保留最近 30 次采样。轻量模式约 3 秒一次，标准模式约 1 秒一次。").font(.caption).foregroundStyle(.secondary)
            Picker("菜单栏延迟目标", selection: Binding(get: { module.menuSite }, set: { module.chooseSite($0) })) {
                ForEach(ProbeSite.all) { Text($0.id).tag($0.id) }
            }
            HStack {
                Button("切换节点…", action: module.showNodes)
                Button("刷新数据与测速", action: module.refresh)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
