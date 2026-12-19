import AppKit
import Combine
import DeskCore
import SwiftUI

@MainActor
public func makeCard(_ context: DeskContext) -> DeskCard {
    let module = VPNModule(context)
    let card = DeskCard()
    card.smallWidth = { 220 }
    card.view = { AnyView(VPNSurface(module: module, sites: module.sites).disabled(context.preview)) }
    card.settings = { AnyView(VPNSettings(module: module, monitor: module.monitor).disabled(context.preview)) }
    card.start = { module.start() }
    card.stop = { module.stop() }
    card.refresh = { module.refresh() }
    card.visibility = { module.setVisible($0) }
    card.update = { module.updateActivity() }
    card.setMenuRuns { module.menuRuns }
    card.condition = {
        module.monitor.snapshot.isConnected ? .active : .disconnected
    }
    return card
}

@MainActor
private final class VPNModule: ObservableObject {
    let context: DeskContext
    let monitor = MonitorCoordinator()
    let sites = SiteLatencyMonitor()
    @Published private(set) var display = MonitorSnapshot()
    @Published private(set) var menuSite: String
    private var subscription: AnyCancellable?
    private var nodes: NodePickerWindowController?
    private var visible = true
    private var running = false
    private var suspension: Task<Void, Never>?
    private var resting = false
    var size: CardSize { CardSize(rawValue: context.size) ?? .medium }

    init(_ context: DeskContext) {
        self.context = context
        let stored = context.defaults.string(forKey: "menuLatencySite")
        menuSite = ProbeSite.all.first { $0.id == stored }?.id ?? "Google"
    }

    func start() {
        guard !running, !context.preview else { return }
        running = true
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
        nodes?.close()
        nodes = nil
        sites.stop()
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
            DeskMenuRun(monitor.client.title),
            DeskMenuRun(" · ", .separator),
            DeskMenuRun(menuSite + " "),
            DeskMenuRun(ms.map { "\($0) ms" } ?? "—", .latency(ms))
        ]
        if resting && ms != nil { runs.append(DeskMenuRun("（上次）")) }
        return runs
    }

    func switchClient() {
        guard running else { return }
        nodes?.close()
        sites.stop()
        monitor.switchClient()
        configureSites()
        openClient()
    }

    func openClient() {
        guard running else { return }
        let options = NSWorkspace.OpenConfiguration()
        options.activates = true
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: monitor.client.appPath), configuration: options)
    }

    func showNodes() {
        guard running else { return }
        if nodes == nil {
            let picker = NodePickerWindowController()
            picker.onClosed = { [weak self] in self?.nodes = nil }
            nodes = picker
        }
        nodes?.show(client: monitor.client, preferredGroup: monitor.snapshot.groupName) { [weak self] in
            self?.monitor.refresh()
            self?.configureSites()
        }
    }
}

@MainActor
private struct VPNSurface: View {
    @ObservedObject var module: VPNModule
    @ObservedObject var sites: SiteLatencyMonitor
    var body: some View {
        let context = module.context
        FlClashCard(menuSurface: context.glass, size: module.size, siteReadings: sites.readings,
                    siteRoute: sites.routeLabel, onSize: { context.resize($0.rawValue) },
                    menuSite: module.menuSite, onMenuSite: module.chooseSite, onSiteRefresh: { sites.refresh(siteID: $0) },
                    snapshot: module.display, alwaysOnTop: context.pinned, positionLocked: context.locked,
                    onOpen: module.openClient, onSwitch: module.switchClient, onRefresh: module.refresh,
                    onToggleTop: context.togglePin, onToggleLock: context.toggleLock,
                    onQuit: context.disable, onMenuSettings: context.showSettings,
                    onTrafficScope: module.monitor.setTrafficScope, onAppearance: context.showSettings,
                    onChooseNode: module.showNodes)
    }
}

@MainActor
private struct VPNSettings: View {
    @ObservedObject var module: VPNModule
    @ObservedObject var monitor: MonitorCoordinator
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("数据来源", selection: Binding(get: { monitor.client }, set: { value in
                if value != monitor.client { module.switchClient() }
            })) {
                ForEach(ProxyClient.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented)
            Text("切换显示来源会打开对应客户端，不启停 VPN。")
                .font(.caption).foregroundStyle(.secondary)
            if monitor.client == .flclash {
                Picker("网速统计", selection: Binding(get: { monitor.snapshot.trafficScope }, set: { monitor.setTrafficScope($0) })) {
                    ForEach(TrafficScope.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } else {
                LabeledContent("网速统计", value: "隧道总流量")
            }
            Text(monitor.snapshot.trafficHint).font(.callout).foregroundStyle(.secondary)
            if monitor.client == .flclash {
                Text("曲线保留最近 30 次采样。轻量模式约 3 秒一次，标准模式约 1 秒一次。").font(.caption).foregroundStyle(.secondary)
            }
            LabeledContent("连接状态", value: monitor.snapshot.connectionState)
            Picker("菜单栏延迟目标", selection: Binding(get: { module.menuSite }, set: { module.chooseSite($0) })) {
                ForEach(ProbeSite.all) { Text($0.id).tag($0.id) }
            }
            HStack {
                Button("节点选择与测速…", action: module.showNodes)
                Button("刷新数据与测速", action: module.refresh)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
