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
                Text("预付余额为正时，符合条件的 GCP 赠金优先抵扣。请分别核对两笔金额。Token 同步不会刷新余额。")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                GeminiAmountEditor(store: store, isGrant: true)
                GeminiAmountEditor(store: store, isGrant: false)
                HStack {
                    Text("预付基准 " + (store.gemini.prepaidReference?.displayText ?? "—"))
                    if let debit = store.gemini.prepaidDecrease {
                        Text("已动用 " + debit.displayText).foregroundStyle(.orange)
                    }
                    Spacer()
                    Button("以当前预付为新基准") { store.resetPrepaidReference() }
                        .disabled((store.gemini.balance?.value.amount ?? 0) <= 0 || store.gemini.balance?.value == store.gemini.prepaidReference)
                        .help("再次充值后可重新设置，原先的差额将归零")
                }.font(.caption)
                Text("赠金用尽后，负数表示预付余额较基准减少的金额。卡片每分钟检查本地导入文件。自动读取官网需另行配置定时任务，账单可能有延迟。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let alert = store.geminiAlert {
                    Text(alert + "，请暂停调用并核对官网账单。卡片不会自动拦截 API 请求。").foregroundStyle(.orange).font(.callout)
                }
                Divider()
                monitoring
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
        }.onAppear {
            project = store.gemini.project ?? ""
        }
    }

    private var monitoring: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Token 趋势").font(.headline)
                Text(store.gemini.project.map { "监测项目  " + $0 } ?? "可选 · 未连接")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Link("查看项目 ↗", destination: URL(string: "https://aistudio.google.com/projects")!)
            }
            Text("通过 Google Cloud Monitoring 只读同步指定项目的 GenerateContent 输入配额用量和输出 Token。首次连接需准备桌面应用 OAuth 客户端文件。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            DisclosureGroup("如何连接 Google 用量", isExpanded: $showHelp) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("1. 从 AI Studio 复制项目 ID 或项目号，确认项目已启用 Cloud Monitoring API，登录账号有 Monitoring Viewer 等读取权限。")
                    Text("2. 从 Google Auth Platform 获取「桌面应用」类型的 OAuth 客户端 JSON。外部应用处于测试模式时，测试账号通常每 7 天需重新授权。")
                    Text("3. 输入项目 ID，选择文件后在系统浏览器完成授权。应用仅请求 monitoring.read，本机钥匙串用于保存连接。")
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
                    Button("选择 JSON 并授权…") { chooseClient() }
                        .disabled(!GoogleMonitoring.validProject(projectID))
                    if store.googleConnection != nil {
                        Button(store.googleRefreshing ? "同步中…" : "立即同步") {
                            store.refreshGoogle(force: true)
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
            if let fileError { Text(fileError).font(.caption).foregroundStyle(.orange) }
            if store.googleAuthorizing { Text("请在浏览器完成授权，3 分钟后自动取消。").font(.callout) }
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

    private func chooseClient() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.allowsMultipleSelection = false
        picker.canChooseDirectories = false
        picker.title = "选择 Google 桌面应用 OAuth 客户端 JSON"
        guard picker.runModal() == .OK, let url = picker.url else { return }
        fileError = nil
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 65_536,
              let data = try? Data(contentsOf: url) else {
            fileError = "无法读取客户端文件，请选择 Google 桌面应用 OAuth 客户端 JSON"
            return
        }
        store.connectGoogle(project: projectID, clientJSON: data)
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
                Text(record?.value.displayText ?? "—").font(.headline).monospacedDigit()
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
