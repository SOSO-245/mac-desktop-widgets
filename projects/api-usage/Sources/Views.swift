import SwiftUI
import AppKit
import ServiceManagement

enum APIBalanceLabel {
    static let openAI = "OpenAI 余额"
    static let gemini = "Gemini 余额"
    static let deepSeek = "DeepSeek 余额"
    static let silicon = "硅基流动 余额"
}

let mint = Color(red: 0.35, green: 1, blue: 0.77)
let muted = Color(red: 0.66, green: 0.75, blue: 0.85)

private func siliconRecordText(_ label: String, _ record: Record<SiliconAmount>?, using fx: DisplayCurrency = .init()) -> String {
    guard let record else { return label + " · 尚未读到" }
    let amount = record.value
    let detail = fx.converted(amount.amount, amount.currency).code == amount.currency
        ? "" : "（原币 " + DisplayCurrency().text(amount.amount, amount.currency) + "）"
    return label + " " + fx.text(amount.amount, amount.currency) + detail + " · 缓存于 " + record.date.formatted()
}

struct Glass: NSViewRepresentable {
    var radius: CGFloat = 28
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView(); v.material = .hudWindow; v.blendingMode = .behindWindow; v.state = .active; v.appearance = NSAppearance(named: .darkAqua); return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
struct Card: View {
    @ObservedObject var store: Store
    var size: String = "large"
    var desktop = false
    var refresh: () -> Void = {}
    #if !UNIFIED_DESK
    var lock: () -> Void = {}
    #endif
    var settings: () -> Void = {}
    #if UNIFIED_DESK
    var glass = true
    var brightness = -45.0
    var transparency = 20.0
    #else
    @AppStorage("locked") var locked = true
    @AppStorage("glass") var glass = true
    @AppStorage("brightness") var brightness = -45.0
    @AppStorage("transparency") var transparency = 20.0
    #endif
    @AppStorage("darkness") var darkness = 0.65
    #if !UNIFIED_DESK
    @AppStorage("selection") var selection = "openai"
    #endif
    private var openHelp: String {
        let remaining = store.remainingUSD(at: Date()).map { DisplayCurrency().text($0, "USD") } ?? "—"
        return "OpenAI 余额 " + remaining + " · " + store.periodLabel + " " + store.costs(using: .init()) +
            "\n本期额度减美元费用，非官方余额。点击查看官方用量。"
    }
    private var deepHelp: String {
        "DeepSeek 余额 " + store.balances(using: .init()) + " · 点击查看官方账单"
    }
    func openProvider(_ p: String) {
        guard !store.preview else { return }
        if p == "gemini" { store.focusGemini = true; settings(); return }
        if p == "siliconflow" { SiliconWebLogin.shared.show(); return }
        let url = p == "openai" ? "https://platform.openai.com/usage" : p == "deepseek" ? "https://platform.deepseek.com/usage" : "https://cloud.siliconflow.cn/"
        NSWorkspace.shared.open(URL(string: url)!)
    }
    var points: [CostPoint] { store.snapshot.costHistory?.value ?? [] }
    private var siliconLoginExpired: Bool {
        #if UNIFIED_DESK
        return store.siliconNeedsLogin
        #else
        return !store.preview && SiliconWebLogin.shared.needsLogin
        #endif
    }
    private var siliconBillCaption: String {
        guard let bill = store.siliconCurrentBill else { return "本月未读到" }
        return "本月缓存 " + store.siliconText(bill)
    }
    private var siliconCaption: String {
        let balance = store.displayedSilicon.siliconBalance
        var caption = balance == nil ? "余额未读到" : "余额缓存"
        if siliconLoginExpired {
            caption = "登录过期 · " + caption
        } else if size == "large", let balance {
            caption += " " + balance.date.formatted(date: .numeric, time: .shortened)
        }
        if store.temporarySilicon != nil { caption = "仅本次 · " + caption }
        return size == "large" ? caption : caption + " · " + siliconBillCaption
    }
    private var siliconHelp: String {
        let action = siliconLoginExpired ? "请重新网页登录并确认，恢复自动同步。" : "点击打开登录与账单窗口，也可手动缓存当前页面的读数。"
        return [siliconRecordText("余额", store.displayedSilicon.siliconBalance),
                siliconRecordText("本月账单", store.siliconCurrentBill), action].joined(separator: "\n")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: size == "large" ? 10 : size == "medium" ? 6 : 8) {
            HStack(spacing: 7) {
                Image(systemName: "chart.bar.xaxis").foregroundStyle(mint)
                Text("API 用量").font(.system(size: size == "small" ? 14 : 18, weight: .bold))
                Spacer(minLength: 1)
                Button(action: refresh) { Image(systemName: "arrow.clockwise").font(.system(size: 12)) }.disabled(store.refreshing).help("刷新 API 数据")
                #if !UNIFIED_DESK
                if desktop { Button(action: lock) { Image(systemName: locked ? "lock.fill" : "lock.open").font(.system(size: 11)).foregroundStyle(.cyan) }.help(locked ? "解锁位置" : "锁定位置") }
                #endif
            }.buttonStyle(.plain)
            if size == "large" { large }
            else if size == "medium" { medium }
            else { small }
        }
        .foregroundStyle(.white).padding(.horizontal, size == "small" ? 14 : 19).padding(.vertical, size == "medium" ? 10 : size == "small" ? 14 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            #if UNIFIED_DESK
            if !glass { coloredBackground }
            #else
            coloredBackground
            #endif
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            #if UNIFIED_DESK
            if !glass { cardBorder }
            #else
            cardBorder
            #endif
        }
    }
    private var cardBorder: some View {
        RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.24), lineWidth: 0.65)
    }
    private var coloredBackground: some View {
        ZStack {
            if !store.preview && glass { Glass(radius: 28) }
            else { Color(red: 0.04, green: 0.10, blue: 0.18).opacity(1-transparency/100) }
            LinearGradient(colors: [Color(red: 0.04, green: 0.14, blue: 0.24).opacity(darkness * (1-transparency/100)), Color(red: 0.13, green: 0.09, blue: 0.25).opacity(darkness * (1-transparency/100))], startPoint: .topLeading, endPoint: .bottomTrailing)
            (brightness > 0 ? Color.white : Color.black).opacity(abs(brightness)/100 * 0.25)
        }
    }
    var large: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(APIBalanceLabel.openAI + " ↗").font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 4)
                    Text(store.estimateText ?? "—").font(.system(size: 23, weight: .medium, design: .rounded))
                        .monospacedDigit().foregroundStyle(mint).lineLimit(1).minimumScaleFactor(0.55)
                }.contentShape(Rectangle()).onTapGesture { openProvider("openai") }.help(openHelp)
                HStack {
                    expenseSummary
                    Spacer(minLength: 2)
                    Text(store.snapshot.usage.map { compact($0.value.total) + " Token" } ?? "Token —")
                        .font(.system(size: 10)).foregroundStyle(muted)
                }
                stateLine(provider: "openai")
            }
            Rectangle().fill(.white.opacity(0.15)).frame(height: 0.5)
            HStack(alignment: .firstTextBaseline) {
                Text(APIBalanceLabel.gemini + " ↗").font(.system(size: 13, weight: .semibold)).fixedSize()
                Text(geminiCaption).font(.system(size: 9)).foregroundStyle(store.geminiAlert == nil ? muted : geminiBar).lineLimit(1).minimumScaleFactor(0.76)
                Spacer(minLength: 3)
                Text(store.geminiPrimary).font(.system(size: 23, weight: .medium, design: .rounded))
                    .monospacedDigit().foregroundStyle(store.geminiAlert == nil ? geminiBar : .red).lineLimit(1).minimumScaleFactor(0.45)
            }.contentShape(Rectangle()).onTapGesture { openProvider("gemini") }.help(geminiHelp)
            UsageBars(store: store, height: 36)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(APIBalanceLabel.deepSeek + " ↗").font(.system(size: 12, weight: .semibold))
                    Text(store.balanceText).font(.system(size: 21, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.cyan).lineLimit(1).minimumScaleFactor(0.52)
                    stateLine(provider: "deepseek")
                    Spacer(minLength: 1)
                    Text("本月消耗 · 官网查询 ↗").font(.system(size: 10)).foregroundStyle(muted)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle()).onTapGesture { openProvider("deepseek") }.help(deepHelp)
                Rectangle().fill(.white.opacity(0.13)).frame(width: 0.5)
                VStack(alignment: .leading, spacing: 4) {
                    Text(APIBalanceLabel.silicon + " ↗").font(.system(size: 12, weight: .semibold))
                    Text(store.siliconBalanceText).font(.system(size: 21, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.cyan).lineLimit(1).minimumScaleFactor(0.52)
                    HStack(spacing: 4) {
                        Circle().fill(store.displayedSilicon.siliconBalance == nil ? Color.gray : .orange).frame(width: 4,height: 4)
                        Text(siliconCaption).lineLimit(1).minimumScaleFactor(0.8)
                    }.font(.system(size: 9)).foregroundStyle(muted)
                    Spacer(minLength: 1)
                    Text(siliconBillCaption)
                        .font(.system(size: 10)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.75)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .contentShape(Rectangle()).onTapGesture { openProvider("siliconflow") }.help(siliconHelp)
            }.frame(maxHeight: .infinity)
            HStack { Circle().fill(store.preview ? .orange : mint).frame(width: 4, height: 4); Text(store.preview ? "示例数据" : store.periodRange); Spacer(); Button("设置连接", action: settings).buttonStyle(.plain).foregroundStyle(.cyan) }.font(.system(size: 9)).foregroundStyle(muted)
        }.frame(maxHeight: .infinity, alignment: .topLeading)
    }
    private var geminiCaption: String {
        guard store.gemini.grant != nil || store.gemini.balance != nil else { return store.geminiDetail }
        let kind = store.gemini.prepaidDecrease != nil ? "已用预付" : store.geminiTitle
        return kind + " · " + store.geminiDetail
    }
    private var geminiHelp: String {
        var lines = [String]()
        if let g = store.gemini.grant { lines.append("GCP 赠金 " + g.value.displayText + " · " + g.date.formatted()) }
        if let p = store.gemini.balance { lines.append("预付余额 " + p.value.displayText + " · " + p.date.formatted()) }
        if let debit = store.gemini.prepaidDecrease { lines.append("负数代表预付余额较基准减少 " + debit.displayText) }
        if let alert = store.geminiAlert { lines.append(alert + "，请先核对账单再继续调用") }
        if let estimate = store.gemini.localEstimate {
            lines.append("自上次校准后估算消耗 " + GeminiBalance(amount:estimate,currency:store.gemini.grant?.value.currency ?? "JPY").shortEstimate)
        }
        if let note = store.gemini.activeLedger?.warning { lines.append(note) }
        if let last = store.gemini.activeLedger?.checked { lines.append("监测同步 " + last.formatted()) }
        lines.append("点击查看 Google 余额与 Token 同步设置")
        return lines.joined(separator: "\n")
    }

    private func metric(_ label: String, _ value: String, color: Color, provider: String, help: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(label + " ↗").font(.system(size: 9, weight: .medium)).foregroundStyle(muted).fixedSize()
            Spacer(minLength: 1)
            Text(value).font(.system(size: 17, weight: .medium, design: .rounded))
                .monospacedDigit().foregroundStyle(color).minimumScaleFactor(0.48).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 21).contentShape(Rectangle())
        .onTapGesture { openProvider(provider) }.help(help)
    }
    var medium: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    metric(APIBalanceLabel.openAI, store.estimateText ?? "—", color: mint, provider: "openai", help: openHelp)
                    expenseSummary
                    Spacer(minLength: 2)
                    metric(APIBalanceLabel.gemini, store.geminiPrimary, color: store.geminiAlert == nil ? geminiBar : .red, provider: "gemini", help: geminiHelp)
                    Text(geminiCaption).font(.system(size: 8)).foregroundStyle(store.geminiAlert == nil ? muted : geminiBar).lineLimit(1).minimumScaleFactor(0.72)
                        .onTapGesture { openProvider("gemini") }.help(geminiHelp)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Rectangle().fill(.white.opacity(0.16)).frame(width: 0.6)
                VStack(alignment: .leading, spacing: 1) {
                    metric(APIBalanceLabel.deepSeek, store.balanceText, color: .cyan, provider: "deepseek", help: deepHelp)
                    stateLine(provider: "deepseek")
                    Spacer(minLength: 2)
                    metric(APIBalanceLabel.silicon, store.siliconBalanceText,
                           color: .cyan, provider: "siliconflow", help: siliconHelp)
                    Text(siliconCaption)
                        .font(.system(size: 8)).foregroundStyle(muted).minimumScaleFactor(0.75).lineLimit(1)
                        .onTapGesture { openProvider("siliconflow") }.help(siliconHelp)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(height: 69)
            UsageBars(store: store, height: 25)
        }
    }

    #if UNIFIED_DESK
    private var smallSilicon: some View {
        let bill = store.smallMetric == .siliconBill
        let record = bill ? store.siliconCurrentBill : store.displayedSilicon.siliconBalance
        return VStack(alignment: .leading, spacing: 4) {
            Text(bill ? "余额 " + store.siliconBalanceText : siliconBillCaption)
                .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
            if let record {
                Text("缓存于 " + record.date.formatted(date: .numeric, time: .shortened))
                    .lineLimit(1).minimumScaleFactor(0.74)
            }
            if siliconLoginExpired { Text("登录过期").foregroundStyle(.orange) }
            else if store.temporarySilicon != nil { Text("仅本次登录") }
        }
        .font(.system(size: 9)).foregroundStyle(muted).help(siliconHelp)
        .onTapGesture { openProvider("siliconflow") }
    }
    #endif

    var small: some View {
        #if UNIFIED_DESK
        let metric = store.smallMetric
        let provider = metric.provider
        let google = provider == "gemini"
        let deep = provider == "deepseek"
        let isSilicon = provider == "siliconflow"
        let googleTokens = metric == .gemini24h || metric == .gemini7d
        let remaining = metric == .openaiRemaining
        let title = metric.label
        let value = store.metricValue(metric)
        #else
        let isSilicon = false
        let googleTokens = false
        let remaining = false
        let google = selection == "gemini"
        let deep = selection == "deepseek"
        let provider = google ? "gemini" : deep ? "deepseek" : "openai"
        let title = google ? "Gemini · " + store.geminiTitle : deep ? "DeepSeek · 余额" : selection == "tokens" ? "OpenAI · 本期 Token" : "OpenAI · " + store.periodLabel
        let value = google ? store.geminiPrimary : deep ? store.balanceText : selection == "tokens" ? (store.snapshot.usage.map { compact($0.value.total) } ?? "—") : store.costText
        #endif
        return VStack(alignment: .leading, spacing: 4) {
            Text(title + " ↗").font(.system(size: 9)).foregroundStyle(muted)
                .lineLimit(1).minimumScaleFactor(0.8).onTapGesture { openProvider(provider) }
            Text(value).font(.system(size: 25, weight: .medium, design: .rounded))
                .foregroundStyle(google ? (googleTokens || store.geminiAlert == nil ? geminiBar : .red) : mint).lineLimit(1).minimumScaleFactor(0.3)
                .onTapGesture { openProvider(provider) }
            if isSilicon {
                #if UNIFIED_DESK
                smallSilicon
                #endif
            } else if deep {
                Text("本月消耗 · 官网查询").font(.system(size: 9)).foregroundStyle(muted).onTapGesture { openProvider("deepseek") }
            } else {
                if googleTokens {
                    Text(store.gemini.trend.map { "同步于 " + $0.date.formatted(date: .omitted, time: .shortened) } ?? "暂无统计")
                        .font(.system(size: 9)).foregroundStyle(muted)
                } else if google {
                    Text(geminiCaption).font(.system(size: 8)).foregroundStyle(store.geminiAlert == nil ? muted : geminiBar).lineLimit(1).minimumScaleFactor(0.7)
                        .onTapGesture { openProvider("gemini") }.help(geminiHelp)
                } else if remaining { expenseSummary }
                else { creditSummary }
                UsageBars(store: store, height: 21, narrow: true)
            }
            Spacer(minLength: 0)
            Text(store.preview ? "示例数据" : googleTokens ? "查看 Google 用量设置" : google ? "点击核对赠金与预付" : "点击查看官方账单")
                .font(.system(size: 8)).foregroundStyle(muted).onTapGesture { openProvider(provider) }
        }
    }
    private var expenseSummary: some View {
        let amount = store.costText
        let note = store.allowanceText.map { "额度 " + $0 } ?? "请设置额度"
        return Text("\(store.periodLabel) \(amount) · \(note)")
            .font(.system(size: 8)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.68)
            .help(openHelp).onTapGesture { openProvider("openai") }
    }
    @ViewBuilder var creditSummary:some View {
        if let allowance=store.allowanceText {
            let period = String(store.periodLabel.prefix(2))
            let remaining = store.estimateText ?? "—"
            Text("\(period)额度 \(allowance) · 余额 \(remaining)")
                .font(.system(size:8)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.7)
                .help("手动额度减去本期官方费用，非官方账户余额；不计算其他余额、退款或抵扣规则。项目筛选时不显示余额。")
        }
    }
    func stateLine(provider: String) -> some View {
        let error = provider == "openai" ? store.errors["openai"] ?? store.errors["costs"] ?? store.errors["usage"] : store.errors["deepseek"]
        let date = provider == "openai" ? store.snapshot.costs?.date : store.snapshot.balances?.date
        return HStack(spacing: 4) {
            Circle().fill(error != nil ? Color.orange : date == nil ? Color.gray : mint).frame(width: 4, height: 4)
            if store.refreshing { Text("正在刷新 · 保留上次读数") }
            else if error != nil { Text("读取失败 · 查看设置") }
            else if let date { Text("更新 " + date.formatted(date: .omitted, time: .shortened)) }
            else { Button("待连接 · 点此设置", action: settings).buttonStyle(.plain) }
        }.font(.system(size: 9)).foregroundStyle(muted)
    }
}
struct SettingsPanel: View {
    @ObservedObject private var silicon = SiliconWebLogin.shared
    @ObservedObject var store: Store
    var changed: () -> Void
    @State private var creditDraft=CreditSchedule()
    @State private var openKey = ""
    @State private var deepKey = ""
    @State private var project = UserDefaults.standard.string(forKey: "project") ?? ""
    @AppStorage("interval") private var interval = 5
    #if !UNIFIED_DESK
    @AppStorage("selection") private var selection = "openai"
    @AppStorage("size") private var size = "large"
    @AppStorage("darkness") private var darkness = 0.65
    @AppStorage("glass") private var glass = true
    @AppStorage("brightness") private var brightness = -45.0
    @AppStorage("transparency") private var transparency = 20.0
    @AppStorage("menuColor") private var menuColor = "mint"
    @AppStorage("menuIcon") private var menuIcon = true
    @AppStorage("desktopVisible") private var desktopVisible = true
    @AppStorage("locked") private var locked = true
    @State private var login = SMAppService.mainApp.status == .enabled
    #endif
    var body: some View {
        ScrollViewReader { reader in
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("API 用量卡片").font(.largeTitle.bold())
                Text("OpenAI · Google Gemini · DeepSeek · 硅基流动国内站").foregroundStyle(.secondary)
                #if UNIFIED_DESK
                APIDisplayOptions(store: store, menuChanged: changed)
                ConnectionAccessPanel(store: store)
                #endif
                GroupBox("OpenAI · 组织 API 统计") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("读取自选周期费用和文本生成 Token / 请求数（UTC 日统计）。需要组织 Admin Key；不读取 ChatGPT 或 Codex 订阅套餐。余额暂无官方公开接口。").font(.callout).foregroundStyle(.secondary)
                        SecureField(store.hasOpenAI ? "输入新 Admin Key 替换原连接" : "组织 Admin Key", text: $openKey)
                        TextField("项目 ID（可选；留空显示全组织）", text: $project)
                        HStack {
                            Button("保存并读取") { store.saveConnection("openai", key: openKey, project: project); openKey = "" }.disabled(openKey.isEmpty || store.refreshing)
                            Button("移除连接", role: .destructive) { store.remove("openai") }.disabled(!store.hasOpenAI || store.refreshing)
                            Spacer(); Link("官方用量控制台 ↗", destination: URL(string: "https://platform.openai.com/usage")!)
                        }
                        Text("OpenAI 余额 \(store.estimateText ?? "—")    \(store.periodLabel) \(store.costText)").font(.headline)
                        if store.displayCurrency.code != "original" {
                            let raw = store.remainingUSD(at: Date()).map { DisplayCurrency().text($0, "USD") } ?? "—"
                            Text("原币余额 " + raw + " · 费用 " + store.costs(using: .init())).font(.caption).foregroundStyle(.secondary)
                        }
                        GroupBox("统计周期与到账额度") {
                            VStack(alignment:.leading,spacing:10) {
                                Stepper("每月 \(creditDraft.startDay) 日开始新周期",value:$creditDraft.startDay,in:1...31)
                                TextField("之后每期额度（USD；留空不显示余额）",text:$creditDraft.regularUSD)
                                Toggle("首次到账单独设置",isOn:$creditDraft.firstEnabled)
                                if creditDraft.firstEnabled {
                                    DatePicker("首次到账日",selection:$creditDraft.firstStart,in:...Date(),displayedComponents:.date)
                                        .environment(\.timeZone,TimeZone(secondsFromGMT:0)!)
                                    TextField("首次到账额度（USD）",text:$creditDraft.firstUSD)
                                }
                                Text("当前已保存："+store.periodRange).font(.caption).foregroundStyle(.secondary)
                                if let allowance=store.allowanceText {
                                    Text("本期手动额度："+allowance+" · 余额："+(store.estimateText ?? "—")).font(.callout)
                                }
                                HStack {
                                    Button("保存周期并重新统计") {store.saveCreditSchedule(creditDraft);changed()}
                                        .disabled(store.refreshing || !creditDraft.valid)
                                    Link("官网余额 / Credit grants ↗",destination:URL(string:"https://platform.openai.com/settings/organization/billing/credit-grants")!)
                                }
                                Text("按 UTC 自然日累计；首日包含当天到账前的消费。首次额度只用于首次周期，后续按每期额度重新计算，不滚存。显示值并非官方余额，不包含退款或抵扣优先级；账单有延迟时以官网为准。项目筛选时不显示余额。").font(.caption).foregroundStyle(.secondary)
                            }.padding(8)
                        }
                        CostChart(points: store.snapshot.costHistory?.value ?? [], height: 72, fx: store.displayCurrency)
                            .contentShape(Rectangle()).onTapGesture { NSWorkspace.shared.open(URL(string: "https://platform.openai.com/usage")!) }
                        if let r = store.snapshot.usage {
                            Text("输入 \(compact(r.value.input)) · 输出 \(compact(r.value.output)) · 请求 \(compact(r.value.requests))")
                            Text("Token 为文本生成统计，费用范围由官方 Costs API 决定。").font(.caption).foregroundStyle(.secondary)
                            Text("用量最后成功：\(r.date.formatted())").font(.caption).foregroundStyle(.secondary)
                        }
                        if let r = store.snapshot.costs { Text("费用最后成功：\(r.date.formatted())").font(.caption).foregroundStyle(.secondary) }
                        errorText(["openai", "costs", "usage", "history24", "history7"])
                    }.padding(10)
                }
                GeminiSettings(store: store).id("google")
                GroupBox("Token 用量对比") {
                    UsageBars(store: store, height: 78).padding(10)
                }
                GroupBox("DeepSeek · API 余额") {
                    VStack(alignment: .leading, spacing: 10) {
                        SecureField(store.hasDeepSeek ? "输入新 API Key 替换原连接" : "DeepSeek API Key", text: $deepKey)
                        HStack {
                            Button("保存并读取") { store.saveConnection("deepseek", key: deepKey); deepKey = "" }.disabled(deepKey.isEmpty || store.refreshing)
                            Button("移除连接", role: .destructive) { store.remove("deepseek") }.disabled(!store.hasDeepSeek || store.refreshing)
                            Spacer(); Link("官方控制台 ↗", destination: URL(string: "https://platform.deepseek.com/usage")!)
                        }
                        ForEach(store.snapshot.balances?.value ?? [], id: \.currency) { b in
                            let fx = store.displayCurrency
                            Text("\(b.currency) 账户  余额 \(fx.text(b.total, b.currency)) · 充值 \(fx.text(b.topped, b.currency)) · 赠送 \(fx.text(b.granted, b.currency))")
                            if fx.converted(b.total, b.currency).code != b.currency {
                                Text("原币余额 \(money(b.total, b.currency)) · 充值 \(money(b.topped, b.currency)) · 赠送 \(money(b.granted, b.currency))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Text("本月消耗：官网查询。历史用量未提供，余额变化不作为真实消费额。").font(.caption).foregroundStyle(.secondary)
                        if let r = store.snapshot.balances { Text("余额最后成功：\(r.date.formatted())").font(.caption).foregroundStyle(.secondary) }
                        errorText(["deepseek"])
                    }.padding(10)
                }
                GroupBox("硅基流动 · 国内站") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("保存登录后，卡片运行期间约每 30 分钟自动同步余额和本月账单。账单月份按北京时间计算。").foregroundStyle(.secondary)
                        Text(silicon.billingStatus).font(.callout)
                        Text(siliconRecordText("余额", store.displayedSilicon.siliconBalance, using: store.displayCurrency)).font(.callout)
                        Text(siliconRecordText("本月账单", store.siliconCurrentBill, using: store.displayCurrency)).font(.callout)
                        if store.siliconCurrentBill == nil, let r = store.displayedSilicon.siliconMonthly {
                            Text(siliconRecordText((r.period ?? "") + " 历史账单", r, using: store.displayCurrency)).font(.callout)
                        }
                        if let r = store.displayedSilicon.siliconOtherMonth, r.period != store.displayedSilicon.siliconMonthly?.period {
                            Text(siliconRecordText((r.period ?? "") + " 历史账单", r, using: store.displayCurrency)).font(.callout)
                        }
                        Text("也可打开“登录与账单”，在官网余额页或账单页手动缓存读数。").font(.caption).foregroundStyle(.secondary)
                        HStack { Button("登录与账单…") { silicon.show() }; Link("打开控制台 ↗", destination: URL(string: "https://cloud.siliconflow.cn/")!); Link("接口公告 ↗", destination: URL(string: "https://docs.siliconflow.cn/docs/release-notes/overview")!) }
                    }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                }
                GroupBox("显示与刷新") {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("自动刷新", selection: $interval) { ForEach([1,5,15,30], id: \.self) { Text("\($0) 分钟").tag($0) } }.onChange(of: interval) { _, _ in store.schedule() }
                        #if !UNIFIED_DESK
                        Picker("桌面卡片", selection: $size) { Text("小号").tag("small"); Text("中号").tag("medium"); Text("大号").tag("large") }.pickerStyle(.segmented)
                        Picker("菜单栏 / 小号卡片指标", selection: $selection) { Text("OpenAI 本期费用").tag("openai"); Text("Gemini 赠金 / 预付").tag("gemini"); Text("DeepSeek 余额").tag("deepseek"); Text("OpenAI 本期 Token").tag("tokens") }
                        Picker("菜单栏颜色", selection: $menuColor) { Text("荧光绿").tag("mint"); Text("青色").tag("cyan"); Text("粉红").tag("pink"); Text("白色").tag("white") }
                        Toggle("显示菜单栏图标", isOn: $menuIcon)
                        Toggle("毛玻璃背景", isOn: $glass)
                        HStack { Text("明暗"); Slider(value: $brightness, in: -100...100) }
                        HStack { Text("透明度"); Slider(value: $transparency, in: 0...80) }
                        Button("打开桌面工具箱…") { ToolboxBridge.openToolbox() }
                        Toggle("显示桌面卡片", isOn: $desktopVisible)
                        Toggle("锁定卡片位置", isOn: $locked)
                        Toggle("登录后启动", isOn: $login).onChange(of: login) { _, enabled in
                            do { if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }; store.message = SMAppService.mainApp.status == .requiresApproval ? "请在系统登录项中允许启动" : "登录启动设置已更新" }
                            catch { store.message = "登录启动设置失败，请将应用移到应用程序目录后重试"; login = SMAppService.mainApp.status == .enabled }
                        }
                        #endif
                    }.padding(10)
                }
                #if !UNIFIED_DESK
                GroupBox("软件更新") { AppUpdater.shared.settingsContent.padding(10) }
                #endif
                HStack { Button(store.refreshing ? "正在刷新…" : "刷新全部") { store.requestRefresh(manual: true) }.disabled(store.refreshing); Text(store.message).foregroundStyle(.secondary) }
                Text("密钥仅保存在本机钥匙串。只读统计，不发起模型调用。缓存数据可能滞后，以平台账单为准。").font(.caption).foregroundStyle(.secondary)
            }.padding(26)
        }
        #if UNIFIED_DESK
        .frame(maxWidth: .infinity, minHeight: 430, maxHeight: .infinity)
        #else
        .frame(width: 660, height: 740)
        #endif
        .onAppear {
            creditDraft = store.creditSchedule
            if store.focusGemini {
                DispatchQueue.main.async { reader.scrollTo("google", anchor: .top); store.focusGemini = false }
            }
        }
        .onChange(of: store.focusGemini) { _, focus in
            if focus { reader.scrollTo("google", anchor: .top); store.focusGemini = false }
        }
        }
        #if !UNIFIED_DESK
        .onChange(of: selection) { _, _ in changed() }
        .onChange(of: size) { _, _ in changed() }.onChange(of: desktopVisible) { _, _ in changed() }
        .onChange(of: locked) { _, _ in changed() }
        .onChange(of: menuIcon) { _, _ in changed() }.onChange(of: menuColor) { _, _ in changed() }
        #endif
    }
    func errorText(_ fields: [String]) -> some View {
        VStack(alignment: .leading) { ForEach(fields, id: \.self) { field in if let e = store.errors[field] { Text(e).font(.caption).foregroundStyle(.orange) } } }
    }
}
