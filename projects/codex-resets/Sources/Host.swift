import AppKit
import SwiftUI
#if !UNIFIED_DESK
import WidgetKit
#endif
import OSLog

enum ResetEffect: String, CaseIterable {
    case local, remote, electric

    var key: String { "reset.effects." + rawValue }
    var label: String {
        switch self {
        case .local: return "我的点赞飞心"
        case .remote: return "他人点赞飞心"
        case .electric: return "重置电弧"
        }
    }
}

@MainActor
final class ResetViewModel: ObservableObject {
    @Published var selectedPlatform: ResetPlatform
    @Published var codexSnapshot: ResetSnapshot = .empty(for: .codex)
    @Published var antigravitySnapshot: ResetSnapshot = .empty(for: .antigravity)
    @Published var refreshing = false
    @Published var acknowledgedKeys: [String]
    @Published private(set) var effects = Set(ResetEffect.allCases)

    #if UNIFIED_DESK
    private let defaults: UserDefaults
    private var currentMode: Bool?

    func followMode(_ lightweight: Bool) {
        guard currentMode != lightweight else { return }
        currentMode = lightweight
        let enabled = Set(ResetEffect.allCases.filter { effect in
            defaults.object(forKey: effect.key) as? Bool ?? (effect == .local || !lightweight)
        })
        if effects != enabled { effects = enabled }
    }

    func setEffect(_ effect: ResetEffect, enabled: Bool) {
        defaults.set(enabled, forKey: effect.key)
        if enabled { effects.insert(effect) } else { effects.remove(effect) }
        onEffectsChanged?()
    }
    var onEffectsChanged: (() -> Void)?
    var preview = false
    private var stopped = false
    private let codexStore = ResetStore()
    private let otherStore = AntigravityResetStore()
    func stop() {
        stopped = true
        Task { [codexStore, otherStore] in
            await codexStore.shutdown()
            await otherStore.shutdown()
        }
    }
    #endif

    var onPlatformChanged: (() -> Void)?

    init(defaults: UserDefaults = .standard, lightweight: Bool = true) {
        self.selectedPlatform = ResetPlatform.current(in: defaults)
        self.acknowledgedKeys = defaults.stringArray(forKey: "resetPlan.acknowledged") ?? []
        #if UNIFIED_DESK
        self.defaults = defaults
        followMode(lightweight)
        #endif
    }

    var currentSnapshot: ResetSnapshot {
        snapshot(for: selectedPlatform)
    }

    func snapshot(for platform: ResetPlatform) -> ResetSnapshot {
        platform == .codex ? codexSnapshot : antigravitySnapshot
    }

    func selectPlatform(_ platform: ResetPlatform) {
        guard selectedPlatform != platform else { return }
        selectedPlatform = platform
        platform.save()
        onPlatformChanged?()
    }

    func togglePlatform() {
        selectPlatform(selectedPlatform.other)
    }

    func refresh(force: Bool = false) async {
        guard !refreshing else { return }
        refreshing = true
        #if UNIFIED_DESK
        if preview || stopped { refreshing = false; return }
        async let codexTask = codexStore.load(force: force)
        async let agTask = otherStore.load(force: force)
        #else
        async let codexTask = ResetClient.load(platform: .codex, force: force)
        async let agTask = ResetClient.load(platform: .antigravity, force: force)
        #endif
        let (codex, ag) = await (codexTask, agTask)
        codexSnapshot = codex
        antigravitySnapshot = ag
        refreshing = false
        #if !UNIFIED_DESK
        if force {
            WidgetCenter.shared.reloadTimelines(ofKind: resetsWidgetKind)
        }
        #endif
    }

    func activeBanner(at now: Date, viewing: ResetPlatform? = nil) -> ResetAlertBanner? {
        ResetAttention.resolveBanner(
            viewing: viewing ?? selectedPlatform,
            codex: codexSnapshot,
            antigravity: antigravitySnapshot,
            now: now,
            acknowledged: acknowledgedKeys
        )
    }

    func otherPlatformHasAlert(at now: Date, viewing: ResetPlatform? = nil) -> Bool {
        let other = (viewing ?? selectedPlatform).other
        guard let alert = ResetAttention.platformAlert(for: other, snapshot: snapshot(for: other), now: now) else {
            return false
        }
        return !acknowledgedKeys.contains(alert.key)
    }

    func acknowledge(_ key: String) {
        acknowledgedKeys = ResetAttention.acknowledging(key, in: acknowledgedKeys)
        UserDefaults.standard.set(acknowledgedKeys, forKey: "resetPlan.acknowledged")
        onPlatformChanged?()
    }
}

struct LiveResetCardContainer: View {
    @ObservedObject var store: ResetViewModel
    @ObservedObject var codexReactions: LiveReactions
    @ObservedObject var antigravityReactions: LiveReactions
    let size: CardSize
    let menuSurface: Bool
    let desktopSurface: Bool
    let refreshControls: AnyView?
    let onPlatformChange: (ResetPlatform) -> Void
    let reportOrigin: ((CGPoint) -> Void)?

    var body: some View {
        TimelineView(.everyMinute) { context in
            let now = context.date
            let platform = store.selectedPlatform
            let snapshot = store.currentSnapshot
            let banner = store.activeBanner(at: now, viewing: platform)
            let activeFeed = platform == .codex ? codexReactions : antigravityReactions
            let acknowledge: (() -> Void)? = banner.map { b in { store.acknowledge(b.key) } }
            let inspectAlert: (() -> Void)? = (banner?.isCrossPlatform == true) ? { onPlatformChange(banner!.platform) } : nil

            ResetCard(
                menuSurface: menuSurface,
                desktopSurface: desktopSurface,
                snapshot: snapshot,
                size: size,
                now: now,
                refresh: refreshControls,
                activity: AnyView(ReactionBadge(feed: activeFeed, compact: size == .small)),
                liveWebsite: platform.website,
                acknowledge: acknowledge,
                platform: platform,
                onSelectPlatform: onPlatformChange,
                otherPlatformHasAlert: store.otherPlatformHasAlert(at: now, viewing: platform),
                alertBanner: banner,
                onInspectAlertPlatform: inspectAlert,
                electricEnabled: store.effects.contains(.electric)
            )
            .overlayPreferenceValue(ReactionOriginKey.self) { origin in
                if let reportOrigin {
                    DesktopReactionOrigin(origin: origin, report: reportOrigin)
                } else {
                    ReactionHearts(feed: activeFeed, origin: origin)
                }
            }
            .background {
                if !menuSurface { ResetBackground(platform: platform) }
            }
        }
    }
}

struct ResetManagerView: View {
    @ObservedObject var store: ResetViewModel
    @State private var showingSamples = false
    @State private var simulateCrossAlert = false
    @State private var acknowledgedSample = false

    private var displayedPlatform: ResetPlatform { store.selectedPlatform }

    private var displayedSnapshot: ResetSnapshot {
        showingSamples ? ResetSnapshot.sample(for: displayedPlatform) : store.currentSnapshot
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(displayedPlatform.title)
                            .font(.system(size: 27, weight: .semibold, design: .rounded))
                        Text(displayedPlatform == .codex ? "Codex 重置公告与计划倒计时，一眼掌握。" : "查看团队预告、24 小时 / 3 天 / 5 天重置等级和催重置爱心速度。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("平台", selection: Binding(
                        get: { store.selectedPlatform },
                        set: { store.selectPlatform($0) }
                    )) {
                        Text("Codex").tag(ResetPlatform.codex)
                        Text("反重力").tag(ResetPlatform.antigravity)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 192)

                    Button {
                        NSWorkspace.shared.open(displayedPlatform.website)
                    } label: {
                        Label("打开追踪网站", systemImage: "arrow.up.right")
                    }
                    Button {
                        Task { await store.refresh(force: true) }
                    } label: {
                        Label(store.refreshing ? "正在更新…" : "刷新", systemImage: "arrow.clockwise")
                    }
                    .disabled(store.refreshing || showingSamples)
                }

                #if UNIFIED_DESK
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 24) {
                        ForEach(ResetEffect.allCases, id: \.self) { effect in
                            Toggle(effect.label, isOn: Binding(
                                get: { store.effects.contains(effect) },
                                set: { store.setEffect(effect, enabled: $0) }
                            ))
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    Text("开启他人飞心后，卡片可见时会接收当前平台的实时点赞。关闭电弧仍会显示重置提醒。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                #endif

                HStack(spacing: 8) {
                    Image(systemName: "info.circle")
                        .foregroundStyle(displayedPlatform.accentColor)
                    Text("明确预告可查看团队原帖。反重力的三档等级来自 ResetWhen，爱心速度取自 ResetGemini 的催重置计数。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))

                HStack(spacing: 16) {
                    Text("桌面卡片预览")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                    if showingSamples {
                        Toggle("模拟跨平台计划提醒", isOn: $simulateCrossAlert)
                            .toggleStyle(.switch)
                            .controlSize(.small)
                    }
                    Toggle("显示示例", isOn: $showingSamples)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }
                .onChange(of: showingSamples) { _, _ in acknowledgedSample = false }
                .onChange(of: simulateCrossAlert) { _, _ in acknowledgedSample = false }
                .onChange(of: store.selectedPlatform) { _, _ in acknowledgedSample = false }

                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 20) {
                        preview(.small, label: "小号")
                        preview(.medium, label: "中号")
                    }
                    preview(.large, label: "大号")
                }

                if showingSamples {
                    Text("示例模式仅用于本地预览：Codex 使用霓虹粉红爱心与电纹，反重力使用电光青蓝爱心与电纹；开启“模拟跨平台计划提醒”可预览另一平台的计划提醒，不会发送真实点赞。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                #if !UNIFIED_DESK
                VStack(alignment: .leading, spacing: 7) {
                    Label("添加到桌面", systemImage: "plus.rectangle.on.rectangle")
                        .font(.system(size: 13, weight: .semibold))
                    Text("在桌面点右键 → 编辑小组件 → 搜索“Codex 重置”，选择需要的尺寸；桌面卡片与小组件均支持一键切换 Codex / 反重力。")
                    Text("点击组件可打开对应追踪网站；右上角按钮可请求刷新。后台更新时间由 macOS 调度。")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                #endif
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 820, minHeight: 680)
        #if !UNIFIED_DESK
        .task { await store.refresh() }
        #endif
    }

    private func preview(_ size: CardSize, label: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TimelineView(.everyMinute) { context in
                ResetPreviewCard(
                    snapshot: displayedSnapshot,
                    platform: displayedPlatform,
                    size: size,
                    now: context.date,
                    isSampleMode: showingSamples,
                    simulateCrossAlert: showingSamples && simulateCrossAlert,
                    realBanner: showingSamples ? nil : store.activeBanner(at: context.date, viewing: displayedPlatform),
                    otherHasRealAlert: showingSamples ? simulateCrossAlert : store.otherPlatformHasAlert(at: context.date, viewing: displayedPlatform),
                    onSelectPlatform: { store.selectPlatform($0) },
                    onAcknowledgeReal: { key in store.acknowledge(key) },
                    effects: store.effects
                )
            }
        }
    }
}

struct ResetPreviewCard: View {
    let snapshot: ResetSnapshot
    var platform: ResetPlatform = .codex
    let size: CardSize
    let now: Date
    var isSampleMode: Bool = true
    var simulateCrossAlert: Bool = false
    var realBanner: ResetAlertBanner? = nil
    var otherHasRealAlert: Bool = false
    var onSelectPlatform: ((ResetPlatform) -> Void)? = nil
    var onAcknowledgeReal: ((String) -> Void)? = nil
    var effects = Set(ResetEffect.allCases)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var codexDemoReactions = LiveReactions(platform: .codex, demo: true)
    @StateObject private var antigravityDemoReactions = LiveReactions(platform: .antigravity, demo: true)
    @State private var demoAcknowledged = false

    private var activeDemoFeed: LiveReactions {
        platform == .codex ? codexDemoReactions : antigravityDemoReactions
    }

    private var previewBanner: ResetAlertBanner? {
        if !isSampleMode { return realBanner }
        guard !demoAcknowledged else { return nil }
        if simulateCrossAlert {
            let other = platform.other
            return ResetAlertBanner(
                platform: other,
                key: "demo-cross-\(other.rawValue)",
                title: "\(other.shortTitle) 重置计划示例",
                isCrossPlatform: true
            )
        }
        guard snapshot.announcedPlan != nil else { return nil }
        return ResetAlertBanner(
            platform: platform,
            key: "demo-\(platform.rawValue)",
            title: "重置计划示例",
            isCrossPlatform: false
        )
    }

    private var acknowledgeAction: (() -> Void)? {
        if !isSampleMode {
            return realBanner.map { banner in { onAcknowledgeReal?(banner.key) } }
        }
        return previewBanner == nil ? nil : { demoAcknowledged = true }
    }

    private func updateDemo(shown: Bool = true) {
        let visible = shown && isSampleMode && !reduceMotion
        for feed in [codexDemoReactions, antigravityDemoReactions] {
            #if UNIFIED_DESK
            feed.configure(visible: visible && platform == feed.platform,
                           local: effects.contains(.local), remote: effects.contains(.remote))
            #else
            feed.setActive(visible && platform == feed.platform)
            #endif
        }
    }

    var body: some View {
        let banner = previewBanner
        ResetCard(
            snapshot: snapshot,
            size: size,
            now: now,
            activity: isSampleMode ? AnyView(ReactionBadge(feed: activeDemoFeed, compact: size == .small)) : nil,
            acknowledge: acknowledgeAction,
            platform: platform,
            onSelectPlatform: onSelectPlatform,
            otherPlatformHasAlert: otherHasRealAlert || (banner?.isCrossPlatform == true),
            alertBanner: banner,
            onInspectAlertPlatform: (banner?.isCrossPlatform == true) ? { onSelectPlatform?(banner!.platform) } : nil,
            electricEnabled: effects.contains(.electric)
        )
        .overlayPreferenceValue(ReactionOriginKey.self) { origin in
            if isSampleMode { ReactionHearts(feed: activeDemoFeed, origin: origin) }
        }
        .onAppear { updateDemo() }
        .onChange(of: effects) { _, _ in updateDemo() }
        .onChange(of: reduceMotion) { _, _ in updateDemo() }
        .onChange(of: isSampleMode) { _, _ in
            updateDemo()
            demoAcknowledged = false
        }
        .onChange(of: platform) { _, _ in
            updateDemo()
            demoAcknowledged = false
        }
        .onChange(of: simulateCrossAlert) { _, _ in demoAcknowledged = false }
        .onDisappear { updateDemo(shown: false) }
        .background(ResetBackground(platform: platform))
        .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        .frame(width: size.width, height: size.height)
        .containerShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

#if !UNIFIED_DESK
@MainActor
final class ResetAppDelegate: NSObject, NSApplicationDelegate {
    private var managerWindow: NSWindow?
    private let store = ResetViewModel()
    private var statusItem: NSStatusItem?
    private let statusPopover = StatusPopover()
    private let desktopCard = LiveDesktopCard()
    private let codexReactions = LiveReactions(platform: .codex)
    private let antigravityReactions = LiveReactions(platform: .antigravity)
    private lazy var desktopReactions = DesktopReactionOverlay(feeds: [codexReactions, antigravityReactions])
    private var displayTimer: Timer?
    private var maintenanceTimer: Timer?
    private var maintenanceTask: Task<Void, Never>?
    private weak var switchMenuItem: NSMenuItem?
    private let navigationLog = Logger(subsystem: "local.homeatlas.CodexResets", category: "navigation")

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL)
        )
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.onPlatformChanged = { [weak self] in
            self?.updateReactionVisibility()
            self?.updateStatusItem()
        }
        WidgetSelfRepair.shared.start()
        installMenu()
        installStatusItem()
        configureSettings()
        maintainData()
        let dt = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateStatusItem() }
        }
        RunLoop.main.add(dt, forMode: .common)
        displayTimer = dt
        WidgetCenter.shared.reloadTimelines(ofKind: resetsWidgetKind)
        maintenanceTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.maintainData() }
        }
        // Window creation belongs to a normal application-open event, not launch.
        // A widget URL can start this process without ever showing a manager.
    }

    private func maintainData() {
        guard maintenanceTask == nil else { return }
        maintenanceTask = Task { [weak self] in
            guard let self else { return }
            await self.store.refresh()
            self.updateStatusItem()
            self.maintenanceTask = nil
            WidgetCenter.shared.reloadTimelines(ofKind: resetsWidgetKind)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        displayTimer?.invalidate()
        maintenanceTimer?.invalidate()
        maintenanceTask?.cancel()
        codexReactions.setActive(false)
        antigravityReactions.setActive(false)
        desktopReactions.setActive(false)
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        navigationLog.notice("Normal application launch requested management")
        showManager()
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        navigationLog.notice("Application reopen requested management")
        showManager()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func handleURL(_ event: NSAppleEventDescriptor, withReplyEvent reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: text) else { return }
        application(NSApp, open: [url])
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let destination = urls.compactMap({ ResetNavigation.websiteDestination(for: $0) }).first else { return }
        managerWindow?.orderOut(nil)
        AppSettingsController.shared.close()
        navigationLog.notice("Widget website route; management visible: \(self.managerWindow?.isVisible ?? false)")
        guard NSWorkspace.shared.open(destination) else {
            let alert = NSAlert()
            alert.messageText = "无法打开追踪网站"
            alert.informativeText = "请检查默认浏览器设置，或在浏览器访问 \(destination.host ?? "codex-resets.com")。"
            alert.runModal()
            return
        }
    }

    @objc private func showManager() {
        statusPopover.close()
        AppSettingsController.shared.close()
        if managerWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 850, height: 730),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Codex / 反重力重置"
            window.identifier = NSUserInterfaceItemIdentifier("CodexResetsManager")
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.contentMinSize = NSSize(width: 820, height: 680)
            window.contentView = NSHostingView(rootView: ResetManagerView(store: store))
            window.center()
            managerWindow = window
        }
        managerWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        navigationLog.notice("Management window shown")
    }

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: store.selectedPlatform.symbolName, accessibilityDescription: "重置监测")
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        let switchItem = NSMenuItem(
            title: "切换到\(store.selectedPlatform.other.title)",
            action: #selector(togglePlatformFromMenu),
            keyEquivalent: ""
        )
        switchItem.target = self
        menu.addItem(switchItem)
        switchMenuItem = switchItem
        menu.addItem(.separator())

        for (title, action) in [
            ("管理与预览…", #selector(showManager)),
            ("打开当前追踪网站", #selector(openWebsite)),
            ("刷新全部平台数据", #selector(refreshStatus))
        ] {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
            entry.target = self
            menu.addItem(entry)
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出重置监测", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        AppSettingsController.shared.installMenuItem(in: menu)
        statusItem = item

        statusPopover.attach(
            to: item,
            menu: menu,
            size: NSSize(width: 344, height: 344),
            openTitle: "管理与预览",
            open: { [weak self] in self?.showManager() },
            desktopOptions: true,
            content: { [weak self] native in
                guard let self else { return AnyView(EmptyView()) }
                let refreshBtn = AnyView(
                    Button(action: { [weak self] in self?.refreshStatus() }) {
                        Image(systemName: "arrow.clockwise")
                    }.buttonStyle(.plain)
                )
                return AnyView(
                    LiveResetCardContainer(
                        store: self.store,
                        codexReactions: self.codexReactions,
                        antigravityReactions: self.antigravityReactions,
                        size: .large,
                        menuSurface: native,
                        desktopSurface: false,
                        refreshControls: refreshBtn,
                        onPlatformChange: { [weak self] platform in self?.store.selectPlatform(platform) },
                        reportOrigin: nil
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
                    .containerShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
                    .environment(\.colorScheme, .dark)
                )
            }
        )

        desktopCard.start(title: "重置监测", menu: menu, refresh: { [weak self] in self?.refreshStatus() }) { [weak self] size, plain, controls in
            guard let self else { return AnyView(EmptyView()) }
            let family: CardSize = size == "small" ? .small : size == "large" ? .large : .medium
            return AnyView(
                LiveResetCardContainer(
                    store: self.store,
                    codexReactions: self.codexReactions,
                    antigravityReactions: self.antigravityReactions,
                    size: family,
                    menuSurface: plain,
                    desktopSurface: true,
                    refreshControls: controls,
                    onPlatformChange: { [weak self] platform in self?.store.selectPlatform(platform) },
                    reportOrigin: { [weak self] point in self?.desktopReactions.setOrigin(point) }
                )
            )
        }
        desktopCard.changed = { [weak self] in self?.updateReactionVisibility() }
        statusPopover.visibilityChanged = { [weak self] in self?.updateReactionVisibility() }
        updateReactionVisibility()
        updateStatusItem()
    }

    @objc private func togglePlatformFromMenu() {
        store.togglePlatform()
    }

    private func updateReactionVisibility() {
        let cardsActive = desktopCard.visible || statusPopover.isShown
        codexReactions.setActive(cardsActive && store.selectedPlatform == .codex)
        antigravityReactions.setActive(cardsActive && store.selectedPlatform == .antigravity)
        desktopReactions.setActive(desktopCard.visible)
    }

    private func nsColor(for tone: ResetMenuTone) -> NSColor {
        switch tone {
        case .green: return NSColor(srgbRed: 0.40, green: 1, blue: 0.68, alpha: 1)
        case .pink: return NSColor(srgbRed: 1.00, green: 0.35, blue: 0.64, alpha: 1)
        case .cyan: return NSColor(srgbRed: 0.18, green: 0.80, blue: 1.00, alpha: 1)
        case .neutral: return .white
        }
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        let now = Date()
        let platform = store.selectedPlatform
        switchMenuItem?.title = "切换到\(platform.other.title)"

        let display = ResetMenuDisplay.makeCrossPlatformAware(
            viewing: platform,
            codex: store.codexSnapshot,
            antigravity: store.antigravitySnapshot,
            now: now,
            acknowledged: store.acknowledgedKeys
        )
        let menuFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let attributed = NSMutableAttributedString(string: " ", attributes: [.font: menuFont])
        for segment in display.segments {
            attributed.append(NSAttributedString(
                string: segment.text,
                attributes: [.font: menuFont, .foregroundColor: nsColor(for: segment.tone)]
            ))
        }
        button.attributedTitle = attributed

        let activeSnapshot = store.currentSnapshot
        var tooltip = "\(platform.title) · \(display.text)\n网站：\(platform.website.host ?? "codex-resets.com")"
        if let deadline = activeSnapshot.announcedPlan?.scheduledFor {
            tooltip += "\n计划时间：" + deadline.formatted(date: .complete, time: .standard)
        }
        if platform == .antigravity && activeSnapshot.announcedPlan == nil {
            tooltip += "\n" + activeSnapshot.likelihoodText(at: now) + " · " + activeSnapshot.heartPace
            tooltip += "\n" + (activeSnapshot.heartEvidence ?? "同频次日重置：积累可对照的 24 小时观测中")
        }
        if let intervals = activeSnapshot.intervalStats {
            tooltip += String(format: "\n历史中位间隔 %.1f 天", intervals.medianDays)
        }
        if let banner = store.activeBanner(at: now), banner.isCrossPlatform {
            tooltip += "\n跨平台提醒：\(banner.title)"
        }
        tooltip += "\n" + activeSnapshot.freshness(at: now) + " · 显示每秒更新，公共数据每分钟检查"
        button.toolTip = tooltip
        button.setAccessibilityLabel("\(platform.title) \(display.text)")

        let symbolName = (display.tone == .cyan) ? ResetPlatform.antigravity.symbolName
            : (display.tone == .pink) ? ResetPlatform.codex.symbolName
            : platform.symbolName
        let iconColor = nsColor(for: display.tone)
        let symbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(paletteColors: [iconColor]))
        symbol?.isTemplate = false
        button.image = symbol
        button.imagePosition = .imageLeading
        MenuCustomizationPanel.apply(button, fields: customMenuFields(now: now), icon: button.image)
    }

    private func customMenuFields(now: Date = Date()) -> [MenuField] {
        let snapshot = store.currentSnapshot
        let display = ResetMenuDisplay.makeCrossPlatformAware(
            viewing: store.selectedPlatform,
            codex: store.codexSnapshot,
            antigravity: store.antigravitySnapshot,
            now: now,
            acknowledged: store.acknowledgedKeys
        )
        let key: String
        let defaultColor: NSColor
        switch display.tone {
        case .green:
            key = "elapsed"; defaultColor = MenuCustomization.color("#66FFAD")
        case .pink:
            key = "planned"; defaultColor = MenuCustomization.color("#FF59A3")
        case .cyan:
            key = "antigravity"; defaultColor = MenuCustomization.color("#2ECCFF")
        case .neutral:
            key = "neutral"; defaultColor = .white
        }
        let color = MenuCustomization.color(MenuCustomization.hex(defaultColor))
        let last = snapshot.status?.stats.lastResetAt ?? snapshot.status?.latestReset?.announcedAt ?? snapshot.history.map(\.announcedAt).max()
        return [
            MenuField(id: "timer", title: "重置计时 / 状态", value: display.text, color: color, colorKey: key),
            MenuField(id: "name", title: "当前平台", value: store.selectedPlatform.title, defaultVisible: false),
            MenuField(id: "last", title: "上次重置日期", value: last?.formatted(date: .abbreviated, time: .shortened) ?? "—", defaultVisible: false),
            MenuField(id: "clock", title: "当前时间", value: now.formatted(date: .omitted, time: .shortened), defaultVisible: false)
        ]
    }

    private func configureSettings() {
        ToolboxBridge.shared.start(
            show: { [weak self] visible in self?.desktopCard.setHidden(!visible) },
            size: { [weak self] value in self?.desktopCard.setSize(value) }
        )
        AppSettingsController.shared.configure(title: "重置监测", pages: [
            AppSettingsPage(id: "toolbox", title: "桌面排列", symbol: "square.grid.2x2") { AnyView(ToolboxSettingsLink()) },
            AppSettingsPage(id: "general", title: "通用", symbol: "gearshape") { [weak self] in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(GeneralSettingsPane(store: self.store, showManager: { self.showManager() }, openWebsite: { self.openWebsite() }, refresh: { self.refreshStatus() }))
            },
            AppSettingsPage(id: "desktop", title: "桌面卡片", symbol: "rectangle.on.rectangle") { [weak self] in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(VStack(alignment: .leading, spacing: 24) {
                    self.desktopCard.settingsContent
                    Divider()
                    DesktopAppearanceSettings(model: .shared)
                })
            },
            AppSettingsPage(id: "menubar", title: "菜单栏", symbol: "menubar.rectangle") { [weak self] in
                guard let self else { return AnyView(EmptyView()) }
                return AnyView(VStack(alignment: .leading, spacing: 24) {
                    self.statusPopover.settingsContent
                    Divider()
                    MenuCustomizationView(
                        fields: self.customMenuFields(),
                        fallback: NSImage(systemSymbolName: self.store.selectedPlatform.symbolName, accessibilityDescription: nil),
                        extraColors: [
                            ("elapsed", "无计划：经过时间", MenuCustomization.color("#66FFAD")),
                            ("planned", "Codex 重置计划", MenuCustomization.color("#FF59A3")),
                            ("antigravity", "反重力重置计划", MenuCustomization.color("#2ECCFF")),
                            ("neutral", "未知 / 缓存状态", .white)
                        ]
                    ) { [weak self] in self?.updateStatusItem() }
                })
            },
            AppSettingsPage(id: "updates", title: "更新与版本", symbol: "arrow.down.circle") { AppUpdater.shared.settingsContent }
        ], beforeShow: { [weak self] in self?.statusPopover.close() })
    }

    @objc private func openWebsite() {
        statusPopover.close()
        AppSettingsController.shared.close()
        NSWorkspace.shared.open(store.selectedPlatform.website)
    }

    @objc private func refreshStatus() {
        Task {
            await store.refresh(force: true)
            updateStatusItem()
        }
    }

    private func installMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu(title: "Codex / 反重力重置")
        let managerItem = NSMenuItem(title: "管理与预览…", action: #selector(showManager), keyEquivalent: "")
        managerItem.target = self
        appMenu.addItem(managerItem)
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "隐藏重置监测", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "退出重置监测", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        AppSettingsController.shared.installMenuItem(in: appMenu)
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = windowMenu
        menu.addItem(windowItem)
        NSApp.mainMenu = menu
        NSApp.windowsMenu = windowMenu
    }
}

private struct GeneralSettingsPane: View {
    @ObservedObject var store: ResetViewModel
    let showManager: () -> Void
    let openWebsite: () -> Void
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Codex / 反重力重置监测").font(.headline)
            Text("可切换 Codex 和反重力。数据源公布重置计划后，卡片会显示对应平台的提醒。").foregroundStyle(.secondary)
            Picker("当前监测平台", selection: Binding(get: { store.selectedPlatform }, set: { store.selectPlatform($0) })) {
                Text("Codex 重置").tag(ResetPlatform.codex)
                Text("反重力重置").tag(ResetPlatform.antigravity)
            }.pickerStyle(.segmented)
            HStack {
                Button("管理与预览…", action: showManager)
                Button("打开当前网站", action: openWebsite)
                Button("立即刷新", action: refresh)
            }
            Text("桌面卡片与菜单栏分别设置，关闭设置窗口后会继续在后台同步更新。").font(.callout).foregroundStyle(.secondary)
        }
    }
}

@main
enum CodexResetsApp {
    @MainActor
    static func main() {
        if let flag = CommandLine.arguments.firstIndex(of: "--render-previews") {
            let destination = flag + 1 < CommandLine.arguments.count
                ? CommandLine.arguments[flag + 1] : "."
            Self.renderPreviews(to: URL(fileURLWithPath: destination, isDirectory: true))
            exit(0)
        }
        let application = NSApplication.shared
        let delegate = ResetAppDelegate()
        application.setActivationPolicy(.accessory)
        application.delegate = delegate
        withExtendedLifetime(delegate) {
            application.run()
        }
    }

    @MainActor
    private static func renderPreviews(to destination: URL) {
        do {
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            let sizes: [(CardSize, String)] = [(.small, "small"), (.medium, "medium"), (.large, "large")]
            _ = NSApplication.shared
            for platform in ResetPlatform.allCases {
                let sample = ResetSnapshot.sample(for: platform)
                for (size, name) in sizes {
                    try renderOne(
                        view: ResetPreviewCard(snapshot: sample, platform: platform, size: size, now: Date(), isSampleMode: true, simulateCrossAlert: false, onSelectPlatform: { _ in }),
                        size: size,
                        to: destination.appendingPathComponent("\(platform.rawValue)-\(name)-示例.png")
                    )
                    if platform == .codex {
                        try renderOne(
                            view: ResetPreviewCard(snapshot: sample, platform: platform, size: size, now: Date(), isSampleMode: true, simulateCrossAlert: false, onSelectPlatform: { _ in }),
                            size: size,
                            to: destination.appendingPathComponent("\(name)-示例.png")
                        )
                    }
                }
            }
            // Also render one cross-platform example (Codex viewing + Antigravity cyan electric border)
            try renderOne(
                view: ResetPreviewCard(snapshot: .sample(for: .codex), platform: .codex, size: .medium, now: Date(), isSampleMode: true, simulateCrossAlert: true, onSelectPlatform: { _ in }),
                size: .medium,
                to: destination.appendingPathComponent("cross-codex-to-antigravity-medium.png")
            )
        } catch {
            fputs("预览导出失败：\(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    @MainActor
    private static func renderOne<V: View>(view: V, size: CardSize, to output: URL) throws {
        let frame = NSRect(x: 0, y: 0, width: size.width, height: size.height)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: view)
        host.frame = frame
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.15))
        host.displayIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
            throw NSError(domain: "CodexResets.Preview", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法创建预览画布"])
        }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "CodexResets.Preview", code: 2, userInfo: [NSLocalizedDescriptionKey: "无法编码预览图像"])
        }
        try png.write(to: output, options: .atomic)
        print(output.path)
        window.close()
    }
}
#endif
