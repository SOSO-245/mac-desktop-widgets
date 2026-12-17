import AppKit
import SwiftUI
import Combine
import DeskCore

@MainActor public func makeCard(_ context: DeskContext) -> DeskCard {
    let card = DeskCard()
    if context.preview {
        // No user calendar, contacts, bookmarks, location manager or network in previews.
        card.view = {
            AnyView(CalendarCard(selected: Date(), now: Date(), holidays: HolidaySnapshot(),
                                 size: CalendarSize(rawValue: context.size) ?? .medium)
                .background { if !context.glass { CalendarBackground() } }
                .allowsHitTesting(false).preferredColorScheme(.dark))
        }
        card.settings = { AnyView(Text("预览模式不读取个人日历或联系人。")) }
        card.status = { Almanac.weekday(Date()) }
        return card
    }
    let calendar = CalendarSession(context: context)
    card.view = { AnyView(CalendarSurface(session: calendar).defaultAppStorage(context.defaults)) }
    card.settings = { AnyView(CalendarOptions(session: calendar).defaultAppStorage(context.defaults)) }
    card.start = { calendar.start() }
    card.stop = { calendar.stop() }
    card.refresh = { calendar.refresh() }
    card.status = { calendar.model.data.menuTitle(now: Date(), holidays: calendar.model.holidays) }
    card.visibility = { calendar.isVisible = $0 }
    return card
}

// The calendar window and its existing menu editor request the host settings by page.
@MainActor final class AppSettingsController {
    static let shared = AppSettingsController()
    weak var context: DeskContext?
    func show(_ page: String) { context?.showSettings() }
}

@MainActor private final class CalendarSession: ObservableObject {
    let context: DeskContext
    let model = CalendarModel()
    let weather = CalendarWeatherStore()
    @Published var isVisible = true
    private var window: NSWindow?
    private var closeObserver: AnyCancellable?
    private var observers = Set<AnyCancellable>()
    private var midnight: Timer?
    private var running = false

    init(context: DeskContext) { self.context = context }

    func start() {
        guard !running else { return }
        running = true
        AppSettingsController.shared.context = context
        model.cloudSync.start(model: model)
        weather.start()
        let wake = NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
        let clock = NotificationCenter.default.publisher(for: .NSSystemClockDidChange)
        wake.merge(with: clock).receive(on: RunLoop.main).sink { [weak self] _ in self?.refreshDay() }
            .store(in: &observers)
        refreshDay()
    }

    func refreshDay() {
        guard running else { return }
        model.returnIfIdle()
        if model.followsToday { model.selected = Almanac.clamp(Date()) }
        model.publishBirthdayBadge()
        Task { [weak self] in await self?.model.update() }
        midnight?.invalidate()
        let next = Timer(fire: Almanac.nextMidnight(after: Date()), interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refreshDay() }
        }
        midnight = next
        RunLoop.main.add(next, forMode: .common)
    }

    func stop() {
        running = false
        observers.removeAll()
        midnight?.invalidate()
        closeObserver = nil
        window?.close()
        window?.contentView = nil
        window = nil
        model.stop()
        weather.stop()
        DeskSignals.shared.birthdayUntil = nil
        AppSettingsController.shared.context = nil
    }

    func refresh() {
        Task { [weak self] in
            guard let self, self.running else { return }
            await self.model.update(force: true)
            await self.weather.refresh(force: true)
        }
    }

    func openCalendar() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "万年历"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.minSize = NSSize(width: 800, height: 560)
            w.isReleasedWhenClosed = false
            w.isRestorable = false
            w.contentView = NSHostingView(rootView: CalendarWindow(model: model).defaultAppStorage(context.defaults))
            w.center()
            w.setFrameAutosaveName("Toolbox.CalendarWindow")
            window = w
            closeObserver = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: w)
                .sink { [weak self, weak w] _ in
                    guard let self, let w, self.window === w else { return }
                    w.contentView = nil
                    self.window = nil
                    self.closeObserver = nil
                }
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

private struct CalendarSurface: View {
    @ObservedObject var session: CalendarSession
    @AppStorage("desktopCard.mediumLayout") private var layout = "weather"
    var body: some View {
        let context = session.context
        let controls = HStack(spacing: 6) {
            Button(action: session.openCalendar) { Image(systemName: "calendar") }.help("打开万年历")
            Button(action: session.refresh) { Image(systemName: "arrow.clockwise") }.help("立即刷新")
            Button(action: context.toggleLock) { Image(systemName: context.locked ? "lock.fill" : "lock.open") }
                .foregroundStyle(context.locked ? Color.cyan : .mint)
        }.font(.system(size: 10)).buttonStyle(.plain).focusEffectDisabled()
        CalendarDesktopContent(model: session.model, weather: session.weather,
                               size: CalendarSize(rawValue: context.size) ?? .medium,
                               weatherLayout: layout != "calendar", controls: AnyView(controls),
                               settings: context.showSettings)
            .background { if !context.glass { CalendarBackground() } }
            .environment(\.deskCalendarClockVisible, session.isVisible)
    }
}

private struct CalendarOptions: View {
    let session: CalendarSession
    @AppStorage("desktopCard.mediumLayout") private var layout = "weather"
    @AppStorage("calendarWeather.clock12Hour") private var clock12 = false
    @AppStorage("calendarWeather.trendRange") private var range = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Button("打开万年历", action: session.openCalendar)
                Button("添加生日") { session.openCalendar(); session.model.beginBirthday() }
                Button("添加日程") { session.openCalendar(); session.model.showScheduleEditor = true }
            }
            Picker("中号内容", selection: $layout) {
                Text("月历").tag("calendar")
                Text("日期与天气").tag("weather")
            }.pickerStyle(.segmented)
            Toggle("天气卡片使用 12 小时制", isOn: $clock12)
            Picker("天气趋势", selection: $range) {
                ForEach(WeatherTrendRange.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }.pickerStyle(.segmented)
            Divider()
            CalendarDataSettings(model: session.model, weather: session.weather)
            Divider()
            DisclosureGroup("菜单栏日期显示") { CalendarMenuDefaults(model: session.model) }
            LegacyCalendarImport(model: session.model, sync: session.model.cloudSync)
            CalendarSyncSettings(sync: session.model.cloudSync)
        }
    }
}

private struct LegacyCalendarImport: View {
    @ObservedObject var model: CalendarModel
    @ObservedObject var sync: CalendarCloudSync
    @State private var message = ""

    var body: some View {
        if model.data.birthdays.isEmpty && model.data.schedules.isEmpty && !sync.enabled {
            Button("从旧版万年历导入生日与日程") {
                guard !sync.busy, !sync.enabled else { return }
                do {
                    let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("LunarCalendar/state.json")
                    let next = try CalendarDataStore.importingLegacy(into: model.data, from: file)
                    message = model.apply(next) ? "已导入生日与日程，旧版数据保留。" : model.storageNote
                } catch {
                    message = "未找到可导入的旧版记录，原有文件未变动。"
                }
            }.disabled(sync.busy)
            Text("仅导入本机记录，不关联通讯录或系统日历，不开启 iCloud 同步。")
                .font(.caption).foregroundStyle(.secondary)
        }
        if !message.isEmpty { Text(message).font(.callout) }
    }
}

private struct ClockVisibleKey: EnvironmentKey { static let defaultValue = true }
extension EnvironmentValues {
    var deskCalendarClockVisible: Bool {
        get { self[ClockVisibleKey.self] }
        set { self[ClockVisibleKey.self] = newValue }
    }
}
