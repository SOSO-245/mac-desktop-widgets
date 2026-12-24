import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct GeminiSettings: View {
    @ObservedObject var store: Store
    @State private var project = ""
    @State private var fileError: String?
    @State private var showHelp = false
    private var projectID: String { project.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        GroupBox("Google Gemini · AI Studio") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("结算账户余额").font(.headline)
                    Spacer()
                    Link("打开 AI Studio 账单 ↗", destination: URL(string: "https://aistudio.google.com/billing")!)
                }
                #if UNIFIED_DESK
                if let hint = store.googleAccessHint {
                    HStack {
                        Text("Google 监测 · " + hint).foregroundStyle(.orange)
                        if store.access[.google]?.retry == true {
                            Button("读取已有授权并同步") { store.reauthorize(.google) }
                                .disabled(store.checkingAccess || store.googleAuthorizing)
                        }
                    }
                }
                #endif
                GoogleEstimateEditor(store:store)
                if store.gemini.project == nil {
                    DisclosureGroup("单独录入或清除一笔余额") {
                        GeminiAmountEditor(store:store,isGrant:true)
                        GeminiAmountEditor(store:store,isGrant:false)
                    }
                }
                if let alert = store.geminiAlert {
                    Text(alert + "，请暂停调用并核对官网账单。卡片不会自动拦截 API 请求。").foregroundStyle(.orange).font(.callout)
                }
                Divider()
                monitoring
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }.onAppear { project = store.gemini.project ?? "" }
        .onChange(of:store.gemini.project) { _, value in project = value ?? "" }
    }

    private var monitoring: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("用量与自动校正").font(.headline)
                Text(store.gemini.project.map { "监测项目  " + $0 } ?? "可选 · 未连接")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Link("查看项目 ↗", destination: URL(string: "https://aistudio.google.com/projects")!)
            }
            Text("每 5 分钟通过 Cloud Monitoring 只读查询，重算近期费用。项目 ID 留空时使用服务账号所在项目。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
            HStack {
                Button("导入服务账号 JSON…") { chooseClient(service:true) }
                    .disabled(store.googleAuthorizing || (!projectID.isEmpty && !GoogleMonitoring.validProject(projectID)))
                if let connection = store.googleConnection {
                    let warning = store.googleBlock != nil || store.errors["googleUsage"] != nil
                    let verified = store.googleVerified && !warning && !store.googleRefreshing
                    Image(systemName: warning ? "exclamationmark.triangle.fill" : verified ? "checkmark.circle.fill" : "clock")
                        .foregroundStyle(warning ? Color.orange : verified ? Color.green : Color.secondary)
                    Text(store.googleStatus + (connection.service == nil ? " · Google OAuth" : " · 服务账号"))
                        .font(.callout).foregroundStyle(warning ? Color.orange : Color.primary)
                    if connection.service == nil, connection.credential != nil, store.googleBlock != .client {
                        Button("重新授权") {
                            fileError = nil
                            store.connectGoogle(project: projectID)
                        }
                        .help("使用当前项目已保存的桌面客户端在浏览器中重新授权")
                        .disabled(store.googleAuthorizing || projectID != connection.project)
                    }
                }
            }
            DisclosureGroup("如何连接 Google 用量", isExpanded: $showHelp) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. 从 AI Studio 复制项目 ID 或项目号，确认项目已启用 Cloud Monitoring API，登录账号有 Monitoring Viewer 等读取权限。")
                    Text("2. 推荐使用只有 Monitoring Viewer 权限的服务账号，导入 JSON 后凭据保存在本机钥匙串。请勿分享私钥。")
                    Text("备选方式：从 Google Auth Platform 获取「桌面应用」类型的 OAuth 客户端 JSON。外部应用处于测试模式时，测试账号通常每 7 天需重新授权。")
                    Text("仅 OAuth 方式需要填写项目 ID 并在浏览器授权。两种方式均仅请求 monitoring.read。")
                    HStack {
                        Link("Monitoring API ↗", destination: URL(string: "https://console.cloud.google.com/apis/library/monitoring.googleapis.com")!)
                        Link("OAuth 客户端 ↗", destination: URL(string: "https://console.cloud.google.com/auth/clients")!)
                        Link("管理 Google 授权 ↗", destination: URL(string: "https://myaccount.google.com/connections")!)
                    }
                }.font(.caption).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                TextField("Google Cloud 项目 ID 或项目号", text: $project)
                    .disabled(store.googleAuthorizing)
                if store.googleAuthorizing {
                    ProgressView().controlSize(.small)
                    Button("取消授权") { store.googleAuthorizationTask?.cancel() }
                } else {
                    Button(store.googleConnection?.credential == nil ? "OAuth 授权…" : "更换客户端…") { chooseClient(service:false) }
                        .disabled(!GoogleMonitoring.validProject(projectID))
                    if store.googleConnection != nil {
                        Button(store.googleRefreshing ? "同步中…" : "立即同步") {
                            store.refreshGoogle(force: true, retryBlocked: true)
                        }.disabled(store.googleRefreshing)
                    }
                    if store.gemini.connectionID != nil || store.defaults.bool(forKey: "googleMonitoringEnabled") {
                        Button("断开连接", role: .destructive) { store.disconnectGoogle() }
                            .help("移除本机用量授权和趋势，保留赠金和预付余额")
                    }
                }
            }
            if !projectID.isEmpty && !GoogleMonitoring.validProject(projectID) {
                Text("请填写项目 ID 或项目号，不能使用 Gemini API Key 或项目显示名称。").font(.caption).foregroundStyle(.orange)
            }
            if store.googleBlock != nil && !store.googleRefreshing {
                Text("自动同步已暂停。修复后点“立即同步”，或完成新的授权后自动恢复。")
                    .font(.caption).foregroundStyle(.orange)
            }
            if let fileError { Text(fileError).font(.caption).foregroundStyle(.orange) }
            if store.googleAuthorizing { Text("正在验证只读连接。仅 OAuth 方式需要浏览器确认。").font(.callout) }
            if let reading = store.gemini.trend {
                Text("用量最后同步 " + reading.date.formatted() + " · 按 UTC 统计 · 自动同步间隔至少 5 分钟")
                    .font(.caption).foregroundStyle(.secondary)
                if store.errors["googleUsage"] != nil || store.errors["googleAuth"] != nil {
                    Text("当前显示上次成功同步的趋势。").font(.caption).foregroundStyle(.orange)
                }
                if let note = reading.value.note { Text(note).font(.caption).foregroundStyle(.orange) }
            }
            ForEach(["googleAuth", "googleUsage", "googleCache"], id: \.self) { key in
                if let error = store.errors[key] { Text(error).font(.caption).foregroundStyle(.orange) }
            }
        }
    }

    private func chooseClient(service:Bool) {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        picker.title = service ? "选择本机服务账号 JSON" : "选择 Google 桌面应用 OAuth 客户端 JSON"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        fileError = nil
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 65_536,
              let data = try? Data(contentsOf: url) else {
            fileError = "无法读取 JSON 文件，请确认文件格式和大小"
            return
        }
        if service { store.connectService(data:data,project:projectID) }
        else { store.connectGoogle(project: projectID, clientJSON: data) }
    }
}

private struct GeminiAmountEditor: View {
    @ObservedObject var store: Store
    let isGrant: Bool
    @State private var draft = ""
    @State private var currency = "USD"
    @State private var problem: String?
    private let common = ["USD", "CNY", "HKD", "TWD", "JPY", "EUR", "GBP", "CAD", "AUD", "SGD", "INR", "KRW"]
    private var record: Record<GeminiBalance>? { isGrant ? store.gemini.grant : store.gemini.balance }
    private var label: String { isGrant ? "GCP 赠金" : "预付余额" }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text(label).font(.headline)
                Text(store.geminiText(record?.value, estimated: false)).font(.headline).monospacedDigit()
                if let raw = record?.value, store.displayCurrency.converted(raw.amount, raw.currency).code != raw.currency {
                    Text("原币 " + raw.displayText).font(.caption).foregroundStyle(.secondary)
                }
                if let r = record {
                    Text((r.period == "studio" ? "官网读取 " : "手动导入 ") + r.date.formatted()).font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack {
                Picker(label + "币种", selection: $currency) {
                    ForEach(common, id: \.self) { Text($0).tag($0) }
                    Divider()
                    ForEach(Locale.Currency.isoCurrencies.map(\.identifier).filter {
                        !common.contains($0) && $0 != "XXX" && $0 != "XTS"
                    }.sorted(), id: \.self) { Text($0).tag($0) }
                }.labelsHidden().frame(width: 86)
                TextField("输入" + label, text: $draft).onSubmit { save() }
                Button("粘贴金额") {
                    do {
                        let v = try parse(NSPasteboard.general.string(forType: .string) ?? "")
                        draft = NSDecimalNumber(decimal: v.amount).stringValue
                        problem = nil
                    } catch { draft = ""; problem = error.localizedDescription }
                }
                Button(isGrant ? "保存赠金" : "保存预付") { save() }.disabled(draft.isEmpty)
                Button("清除", role: .destructive) { commit(nil) }.disabled(record == nil)
                    .help("仅清除" + label)
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.orange) }
        }
        .onAppear { currency = record?.value.currency ?? store.gemini.balance?.value.currency ?? store.gemini.grant?.value.currency ?? "USD" }
        .onChange(of: record?.value.currency) { _, new in
            if let new, draft.isEmpty { currency = new }
        }
    }

    private func parse(_ text: String) throws -> GeminiBalance {
        if isGrant { return try GeminiBalance.parseGrant(text, currency: currency) }
        return try GeminiBalance.parse(text, currency: currency)
    }

    private func commit(_ value: GeminiBalance?) {
        if isGrant { store.setGeminiGrant(value) } else { store.setGeminiBalance(value) }
        draft = ""
        problem = nil
    }

    private func save() {
        do { commit(try parse(draft)) }
        catch { problem = error.localizedDescription }
    }
}

private struct GoogleEstimateEditor: View {
    @ObservedObject var store:Store
    @State private var grant = ""
    @State private var prepaid = ""
    @State private var currency = "JPY"
    @State private var rate = ""
    @State private var reset = false
    @State private var editing = false
    @State private var message = ""
    var body:some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text("赠金 " + store.geminiText(store.gemini.shownGrant))
                        .font(.headline).monospacedDigit()
                    Text("预付 " + store.geminiText(store.gemini.shownPrepay))
                }
                Spacer()
                if let amount = store.gemini.localEstimate {
                    VStack(alignment:.trailing,spacing:4) {
                        Text("校准后估算消耗")
                        Text(store.geminiText(GeminiBalance(amount: amount, currency: store.gemini.grant?.value.currency ?? "JPY")))
                            .font(.headline).monospacedDigit()
                    }
                } else { Text("上次确认值").foregroundStyle(.secondary) }
            }.padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:8))
            if let g = store.gemini.grant, let p = store.gemini.balance {
                Text("上次记录  " + g.value.displayText + "  /  " + p.value.displayText + "   ·   " + max(g.date,p.date).formatted())
                if let ref = store.gemini.prepaidReference {
                    Text("预付基准 " + ref.displayText + "。赠金耗尽后，红色负数表示已动用的预付金额。")
                }
            }
            if let warning = store.gemini.activeLedger?.warning { Text(warning).foregroundStyle(.orange) }
            if store.gemini.project != nil && store.gemini.activeLedger == nil {
                Text("请同时校准两笔余额，确认属于当前项目后开始估算。").foregroundStyle(.orange)
            }
            DisclosureGroup("手动校准余额",isExpanded:$editing) {
                VStack(alignment:.leading,spacing:8) {
                    HStack {
                        Picker("币种",selection:$currency) {
                            Text("JPY").tag("JPY"); Text("USD").tag("USD")
                        }.frame(width:108)
                        TextField("GCP 赠金",text:$grant)
                        TextField("预付余额",text:$prepaid)
                        Button("同时校准") { calibrate() }.disabled(grant.isEmpty || prepaid.isEmpty)
                    }
                    Toggle("充值后将本次预付余额设为新基准",isOn:$reset)
                    Text("请填同一时刻的官网金额。保存后从现在起计算，已计入本次余额的历史消费不会再次扣除。")
                        .foregroundStyle(.secondary)
                }.padding(.vertical,5)
            }.font(.callout)
            DisclosureGroup("估算规则和汇率") {
                VStack(alignment:.leading,spacing:6) {
                    Text("仅估算当前项目。按模型标准价和普通上下文计算，缓存、长上下文、工具、批处理和税费可能造成差异。监测数据延迟时自动回算。充值、退款、赠金变化及到期请重新校准。")
                    HStack {
                        Text("1 美元折合")
                        TextField("日元",text:$rate).frame(width:88)
                        Text("日元")
                        Button("更新估算汇率") { updateRate() }
                        Spacer()
                        Link("模型价格 ↗",destination:URL(string:"https://ai.google.dev/gemini-api/docs/pricing")!)
                    }
                    Text("默认采用 2026 年 12 月 1 日欧洲央行参考汇率。调整后将重算本次校准以来的日元估算，实际结算以 Google 账单为准。")
                }.padding(.vertical,6)
            }
            if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
        }.font(.caption).fixedSize(horizontal:false,vertical:true)
        .onAppear {
            if let code = store.gemini.grant?.value.currency, ["JPY","USD"].contains(code) { currency = code }
            rate = NSDecimalNumber(decimal: store.gemini.yenPerDollar ?? GeminiCache.defaultJPY).stringValue
        }
    }
    private func calibrate() {
        do {
            let g = try GeminiBalance.parseGrant(grant,currency:currency)
            let p = try GeminiBalance.parse(prepaid,currency:currency)
            guard p.amount >= 0 else { message="请输入非负预付余额";return }
            store.calibrateGoogle(grant:g,prepaid:p,reset:reset)
            grant = ""; prepaid = ""; editing = false; reset = false
            message = store.errors["googleCache"] ?? "已校准两笔余额"
        } catch { message = error.localizedDescription }
    }
    private func updateRate() {
        guard rate.range(of:#"\A[0-9]{1,5}(?:\.[0-9]{1,8})?\z"#,options:.regularExpression) != nil,
              let v = Decimal(string:rate,locale:Locale(identifier:"en_US_POSIX")),v>0,v<=10000 else {
            message="请输入有效的美元兑日元汇率";return
        }
        store.setYenRate(v);message = store.errors["googleCache"] ?? "已更新日元估算汇率"
    }
}
