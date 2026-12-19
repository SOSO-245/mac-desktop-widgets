#if UNIFIED_DESK
import SwiftUI

enum APIMetric: String, CaseIterable, Identifiable {
    case openaiRemaining, openai, gemini, deepseek, siliconflow, siliconBill, tokens, gemini24h, gemini7d
    var id: String { rawValue }

    static func legacy(in defaults: UserDefaults) -> Self {
        defaults.string(forKey: "selection").flatMap(Self.init(rawValue:)) ?? .openai
    }
    static func small(in defaults: UserDefaults) -> Self {
        defaults.string(forKey: "apiSmallMetric").flatMap(Self.init(rawValue:)) ?? legacy(in: defaults)
    }
    static func menu(in defaults: UserDefaults) -> [Self] {
        let values = defaults.stringArray(forKey: "apiMenuMetrics") ?? []
        let selected = allCases.filter { values.contains($0.rawValue) }
        return selected.isEmpty ? [legacy(in: defaults)] : selected
    }

    var label: String {
        switch self {
        case .openaiRemaining: return "OpenAI 估算余额"
        case .openai: return "OpenAI 本期费用"
        case .gemini: return "Gemini 赠金 / 预付"
        case .deepseek: return "DeepSeek 余额"
        case .siliconflow: return "硅基流动余额"
        case .siliconBill: return "硅基流动本月账单"
        case .tokens: return "OpenAI 本期 Token"
        case .gemini24h: return "Gemini 24 小时 Token"
        case .gemini7d: return "Gemini 7 天 Token"
        }
    }
    var provider: String {
        switch self {
        case .openaiRemaining, .openai, .tokens: return "openai"
        case .gemini, .gemini24h, .gemini7d: return "gemini"
        case .deepseek: return "deepseek"
        case .siliconflow, .siliconBill: return "siliconflow"
        }
    }
    var menuName: String {
        switch self {
        case .openaiRemaining: return "OpenAI 估算余额"
        case .openai: return "OpenAI 费用"
        case .gemini: return "Gemini"
        case .deepseek: return "DeepSeek"
        case .siliconflow: return "硅基"
        case .siliconBill: return "硅基月账"
        case .tokens: return "OpenAI T"
        case .gemini24h: return "Gemini 24h T"
        case .gemini7d: return "Gemini 7d T"
        }
    }
}

extension Store {
    func metricValue(_ metric: APIMetric, now: Date = Date()) -> String {
        switch metric {
        case .openaiRemaining: return remainingText(at: now) ?? "—"
        case .openai: return costText
        case .gemini: return geminiPrimary
        case .deepseek: return balanceText
        case .siliconflow: return siliconBalanceText
        case .siliconBill: return siliconText(siliconCurrentBill)
        case .tokens: return snapshot.usage.map { compact($0.value.total) } ?? "—"
        case .gemini24h, .gemini7d:
            guard let trend = gemini.trend?.value else { return "—" }
            let hourly = metric == .gemini24h
            let window = UsageWindow(hourly: hourly, now: now, openAI: [],
                                     gemini: hourly ? trend.hourly : trend.weekly)
            return window.geminiTotal.map(compact) ?? "—"
        }
    }

    var apiMenuRuns: [DeskMenuRun] {
        let now = Date()
        var runs = [DeskMenuRun]()
        for metric in menuMetrics {
            if !runs.isEmpty { runs.append(DeskMenuRun(" · ", .separator)) }
            runs.append(DeskMenuRun(metric.menuName + " " + metricValue(metric, now: now), .mint))
        }
        return runs
    }

    // Keep the old single selector as a read-only fallback for upgrades.
    func setInMenu(_ metric: APIMetric, enabled: Bool) {
        let updated = APIMetric.allCases.filter { $0 == metric ? enabled : menuMetrics.contains($0) }
        guard !updated.isEmpty, updated != menuMetrics else { return }
        defaults.set(updated.map(\.rawValue), forKey: "apiMenuMetrics")
        menuMetrics = updated
    }
    func setSmallMetric(_ metric: APIMetric) {
        guard metric != smallMetric else { return }
        defaults.set(metric.rawValue, forKey: "apiSmallMetric")
        smallMetric = metric
    }
    func setCurrency(_ code: String) {
        let next = DisplayCurrency(code: code, cny: displayCurrency.cny, jpy: displayCurrency.jpy)
        guard next != displayCurrency else { return }
        defaults.set(next.code, forKey: "apiDisplayCurrency")
        displayCurrency = next
    }
    @discardableResult
    func saveRates(cny: String, jpy: String) -> Bool {
        guard let yuan = DisplayCurrency.parseRate(cny), let yen = DisplayCurrency.parseRate(jpy) else { return false }
        let next = DisplayCurrency(code: displayCurrency.code, cny: yuan, jpy: yen)
        guard next != displayCurrency else { return true }
        defaults.set(NSDecimalNumber(decimal: yuan).stringValue, forKey: "apiUSDToCNY")
        defaults.set(NSDecimalNumber(decimal: yen).stringValue, forKey: "apiUSDToJPY")
        displayCurrency = next
        return true
    }
}

struct APIDisplayOptions: View {
    @ObservedObject var store: Store
    let menuChanged: () -> Void
    @State private var cny: String
    @State private var jpy: String

    init(store: Store, menuChanged: @escaping () -> Void) {
        self.store = store
        self.menuChanged = menuChanged
        _cny = State(initialValue: NSDecimalNumber(decimal: store.displayCurrency.cny).stringValue)
        _jpy = State(initialValue: NSDecimalNumber(decimal: store.displayCurrency.jpy).stringValue)
    }

    private var valid: Bool { DisplayCurrency.parseRate(cny) != nil && DisplayCurrency.parseRate(jpy) != nil }
    private var dirty: Bool {
        DisplayCurrency.parseRate(cny) != store.displayCurrency.cny ||
        DisplayCurrency.parseRate(jpy) != store.displayCurrency.jpy
    }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("菜单栏显示", systemImage: "menubar.rectangle").font(.headline)
                    Text("可多选").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Text("已选 \(store.menuMetrics.count) 项").foregroundStyle(.secondary)
                }
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                    GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 8) {
                    ForEach(APIMetric.allCases) { metric in
                        Toggle(metric.label, isOn: Binding(get: { store.menuMetrics.contains(metric) }, set: {
                            store.setInMenu(metric, enabled: $0)
                            menuChanged()
                        }))
                        .toggleStyle(.checkbox)
                        .disabled(store.menuMetrics == [metric])
                    }
                }
                Text("估算余额按本期额度减美元费用计算，最低为 0。未填额度、缺少本期费用或筛选项目时显示「—」。")
                    .font(.caption).foregroundStyle(.secondary)
                Text("至少保留一项。要隐藏整组，请在“菜单栏显示聚合”中关闭 API 用量。")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Picker("小号卡片", selection: Binding(get: { store.smallMetric }, set: { store.setSmallMetric($0) })) {
                        ForEach(APIMetric.allCases) { metric in Text(metric.label).tag(metric) }
                    }.fixedSize()
                    Text("中号和大号保留四家").font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                Picker("显示货币", selection: Binding(get: { store.displayCurrency.code }, set: {
                    store.setCurrency($0)
                    menuChanged()
                })) {
                    Text("原币").tag("original")
                    Text("人民币 ¥").tag("CNY")
                    Text("美元 $").tag("USD")
                    Text("日元 JP¥").tag("JPY")
                }.pickerStyle(.segmented)
                HStack(spacing: 7) {
                    Text("1 美元 ＝")
                    TextField("7", text: $cny).frame(width: 90).accessibilityLabel("每美元折合人民币")
                    Text("元人民币 ＝")
                    TextField("160", text: $jpy).frame(width: 90).accessibilityLabel("每美元折合日元")
                    Text("日元")
                    Spacer()
                    Button("保存汇率") {
                        if store.saveRates(cny: cny, jpy: jpy) { menuChanged() }
                    }.disabled(!dirty || !valid)
                }
                if !valid {
                    Text("请输入 0.000001 至 1000000 之间的数字，最多 6 位小数。").foregroundStyle(.orange)
                } else if dirty {
                    Text("待保存，当前金额仍按原汇率显示。").foregroundStyle(.orange)
                }
                Text("固定汇率仅用于显示，不联网查询。原始账单、额度输入、余额校准及提醒仍按原币处理。")
                    .font(.caption).foregroundStyle(.secondary)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
#endif
