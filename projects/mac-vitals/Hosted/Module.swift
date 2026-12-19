import AppKit
import SwiftUI
import Combine
import DeskCore

@MainActor public func makeCard(_ context: DeskContext) -> DeskCard {
    let model = VitalsSession(context: context)
    let card = DeskCard()
    card.smallWidth = { model.skin.smallWidth }
    card.view = { AnyView(VitalsSurface(model: model)) }
    card.settings = { AnyView(VitalsOptions(model: model)) }
    card.start = { model.start() }
    card.stop = { model.stop() }
    card.setMenuRuns { model.menuRuns }
    card.update = { model.updateSampling() }
    card.visibility = { model.setVisible($0) }
    card.condition = {
        model.snapshot.fresh() ? .active : .waiting
    }
    return card
}

@MainActor private final class VitalsSession: ObservableObject {
    let context: DeskContext
    private let collector = Collector()
    private var weatherSub: AnyCancellable?
    private var visible = false
    @Published private(set) var snapshot = Metrics()
    @Published private(set) var skin: VitalsSkin
    @Published private(set) var weather = DuckWeather()
    private(set) var timeZone = TimeZone.current.identifier

    init(context: DeskContext) {
        self.context = context
        skin = VitalsSkin(rawValue: context.defaults.string(forKey: "desktopSkin") ?? "") ?? .classic
        if context.preview { snapshot = .sample }
    }

    var menuRuns: [DeskMenuRun] {
        let sample = context.preview ? snapshot : collector.snapshot
        guard sample.fresh() else { return [DeskMenuRun(sample.message)] }
        return [
            DeskMenuRun("CPU " + Metrics.value(sample.cpu, "%")),
            DeskMenuRun(" · ", .separator),
            DeskMenuRun(Metrics.value(sample.power, " W", decimals: 1), .power)
        ]
    }

    func setSkin(_ value: VitalsSkin) {
        guard value != skin, !context.preview else { return }
        context.defaults.set(value.rawValue, forKey: "desktopSkin")
        if value != .duck { DeskSignals.shared.water.removeValue(forKey: context.id) }
        skin = value
        context.invalidate()
    }

    func setVisible(_ flag: Bool) {
        guard visible != flag else { return }
        visible = flag
        if flag, !context.preview { snapshot = collector.snapshot }
        updateSampling()
        if !flag { DeskSignals.shared.water.removeValue(forKey: context.id) }
    }

    func start() {
        guard !context.preview, weatherSub == nil else { return }
        weatherSub = DeskSignals.shared.$duckWeather.removeDuplicates().sink { [weak self] reading in
            guard let self else { return }
            if let reading { self.timeZone = reading.timezone }
            self.weather.observe(reading?.condition, at: reading.map { Date(timeIntervalSince1970: $0.checkedAt) }, now: Date())
        }
        collector.onUpdate = { [weak self] value in
            guard let self, self.visible else { return }
            self.snapshot = value
        }
        updateSampling()
    }

    func updateSampling() {
        guard !context.preview, weatherSub != nil else { return }
        if !visible && !context.menuActive {
            collector.stop()
        } else {
            let period = context.lightweight ? (visible ? 3000 : 6000) : 1000
            collector.start(milliseconds: period)
        }
    }

    func stop() {
        weatherSub?.cancel()
        weatherSub = nil
        collector.onUpdate = nil
        collector.stop()
        DeskSignals.shared.water.removeValue(forKey: context.id)
    }
}

private struct VitalsSurface: View {
    @ObservedObject var model: VitalsSession
    var body: some View {
        let context = model.context
        Group {
            if model.skin == .duck {
                VitalsDuckCard(data: model.snapshot, weather: model.weather, timezone: model.timeZone, size: context.size,
                               locked: context.locked, menuSurface: context.glass, onLock: context.toggleLock)
            } else {
                VitalsCard(menuSurface: context.glass, data: model.snapshot, size: context.size, locked: context.locked,
                           onLock: context.toggleLock, onMenu: context.showSettings)
            }
        }.preferredColorScheme(.dark)
    }
}

private struct VitalsOptions: View {
    @ObservedObject var model: VitalsSession
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("卡片皮肤", selection: Binding(get: { model.skin }, set: model.setSkin)) {
                Text("监测面板").tag(VitalsSkin.classic)
                Text("小鸭子").tag(VitalsSkin.duck)
            }.pickerStyle(.segmented)
            if model.skin == .duck {
                Text("小鸭子随 0–50 W 实时功率移动。天气来自万年历，缺失时按四季切换。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("轻量模式下，卡片可见时每 3 秒采集，只有菜单栏需要时每 6 秒采集。标准模式每秒采集。两处都不显示时停止 macmon。")
                .font(.callout).foregroundStyle(.secondary)
            Text("系统功率为传感器估算，无法取得时显示芯片功率。").font(.caption).foregroundStyle(.secondary)
            Link("macmon · MIT 许可", destination: URL(string: "https://github.com/vladkens/macmon")!)
        }.disabled(model.context.preview)
    }
}
