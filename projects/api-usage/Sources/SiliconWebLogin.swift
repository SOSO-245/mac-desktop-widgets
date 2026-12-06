import AppKit
import SwiftUI
import WebKit

/// Isolated website session. Authentication is retained only in this app's Keychain.
/// No password, page storage, HTML, or cookie values are written to disk or logs.
@MainActor final class SiliconWebLogin: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = SiliconWebLogin()
    private static let account = "siliconflow.web.session.v1"
    private static let console = URL(string: "https://cloud.siliconflow.cn/")!
    private static let billing = URL(string: "https://cloud.siliconflow.cn/me/bills")!
    static let hosts: Set<String> = ["cloud.siliconflow.cn", "account.siliconflow.cn"]
    @Published var status = "请在官方页面登录后点击“保存登录”。"
    @Published private(set) var billingStatus = "保存登录后自动同步本月账单。"
    @Published private(set) var syncingBill = false
    @Published var remember = true
    @Published private(set) var hasSavedSession = false
    private var window: NSWindow?
    var onReading: ((SiliconPageReading) -> Void)?
    var onForget: (() -> Void)?
    private var revision = 0
    private var restoreTask: Task<Bool, Never>?
    private var billingTask: Task<Void, Never>?
    private var billingWebView: WKWebView?
    private var billingLoadFailed = false
    private var lastAttempt: Date?
    private var lastAttemptMonth: String?
    private var needsLogin = false
    private(set) var dataStore = WKWebsiteDataStore.nonPersistent()
    lazy var web: WKWebView = {
        let c = WKWebViewConfiguration(); c.websiteDataStore = dataStore
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = self; v.uiDelegate = self
        return v
    }()
    static func allowed(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == "https" && hosts.contains(url.host ?? "") && (url.port == nil || url.port == 443)
            && url.user == nil && url.password == nil
    }
    private override init() { super.init() }
    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 800), styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
            w.title = "硅基流动 · 官方登录与账单"; w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SiliconLoginPage(model: self)); w.center(); window = w
            Task { await restoreAndOpen() }
        }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
    private func restoreAndOpen() async {
        let token = revision
        let restored = await restoreSession()
        guard token == revision else { return }
        if restored { status = "已恢复本机登录。若官网要求验证，请重新登录。" }
        web.load(URLRequest(url: Self.console))
    }
    private func restoreSession() async -> Bool {
        if hasSavedSession { return true }
        if let restoreTask { return await restoreTask.value }
        let token = revision
        let cookieStore = dataStore.httpCookieStore
        let task = Task { [weak self] in
            do {
                guard let saved = try Vault.read(Self.account), let data = Data(base64Encoded: saved),
                      let rows = try PropertyListSerialization.propertyList(from: data, format: nil) as? [[String:Any]]
                else { return false }
                var restored = false
                for row in rows {
                    guard !Task.isCancelled, self?.revision == token else { return false }
                    let props = Dictionary(uniqueKeysWithValues: row.map { (HTTPCookiePropertyKey(rawValue: $0.key), $0.value) })
                    if let cookie = HTTPCookie(properties: props), Self.isSessionCookie(cookie) {
                        await cookieStore.setCookie(cookie)
                        restored = true
                    }
                }
                guard !Task.isCancelled, let self, self.revision == token else { return false }
                self.hasSavedSession = restored
                if !restored { self.billingStatus = "登录已过期，请重新登录并保存。" }
                return restored
            } catch {
                guard !Task.isCancelled, let self, self.revision == token else { return false }
                self.status = "未能恢复登录，请重新登录。钥匙串可能需要授权。"
                self.billingStatus = self.status
                return false
            }
        }
        restoreTask = task
        return await task.value
    }
    private static func isSessionCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return cookie.isSecure && cookie.isHTTPOnly && (domain == "siliconflow.cn" || hosts.contains(domain)) && (cookie.expiresDate.map { $0 > Date() } ?? true)
    }
    private static func sessionIdentity(_ rows: [[String:Any]]) -> [String:String] {
        var result: [String:String] = [:]
        for row in rows {
            guard let name = row[HTTPCookiePropertyKey.name.rawValue] as? String,
                  let domain = row[HTTPCookiePropertyKey.domain.rawValue] as? String,
                  let path = row[HTTPCookiePropertyKey.path.rawValue] as? String,
                  let value = row[HTTPCookiePropertyKey.value.rawValue] as? String else { continue }
            result[domain + "|" + path + "|" + name] = value
        }
        return result
    }
    func saveLogin() {
        guard web.url?.host == "cloud.siliconflow.cn", Self.allowed(web.url) else {
            status = "请先完成登录，进入官方控制台后再保存。"; return
        }
        guard remember else { status = "本次登录只在当前运行期间保留。"; return }
        let token = revision
        Task {
            let cookies = await dataStore.httpCookieStore.allCookies()
            guard token == revision else { return }
            let rows = cookies.filter(Self.isSessionCookie).compactMap { cookie -> [String:Any]? in
                cookie.properties.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) }
            }
            guard !rows.isEmpty else { status = "尚未发现可保存的安全登录会话，请完成登录后重试。"; return }
            do {
                let data = try PropertyListSerialization.data(fromPropertyList: rows, format: .binary, options: 0)
                let encoded = data.base64EncodedString()
                let changed: Bool
                if let previous = try Vault.read(Self.account), let old = Data(base64Encoded: previous),
                   let oldRows = try PropertyListSerialization.propertyList(from: old, format: nil) as? [[String:Any]],
                   Self.sessionIdentity(oldRows) == Self.sessionIdentity(rows) { changed = false }
                else { changed = true }
                try Vault.save(encoded, account: Self.account)
                invalidateSync()
                if changed { onForget?() }
                hasSavedSession = true
                status = "已保存登录，正在同步本月账单。"
                syncCurrentBill(force: true)
            } catch { status = "登录保存失败，请检查钥匙串授权。" }
        }
    }

    func syncCurrentBill(force: Bool = false) {
        guard billingTask == nil, !needsLogin else { return }
        let now = Date()
        let month = SiliconPageReading.currentMonth(at: now)
        if !force, lastAttemptMonth == month, let lastAttempt,
           now.timeIntervalSince(lastAttempt) < 30 * 60 { return }
        let token = revision
        billingTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if token == revision {
                    billingWebView?.stopLoading()
                    billingWebView = nil
                    billingTask = nil
                    syncingBill = false
                }
            }
            guard await restoreSession(), !Task.isCancelled, token == revision else { return }
            lastAttempt = now
            lastAttemptMonth = month
            syncingBill = true
            billingStatus = "正在同步本月账单…"
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = dataStore
            let page = WKWebView(frame: NSRect(x: 0, y: 0, width: 1040, height: 800), configuration: configuration)
            billingLoadFailed = false
            page.navigationDelegate = self
            billingWebView = page
            page.load(URLRequest(url: Self.billing, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
            await readCurrentBill(from: page, token: token)
        }
    }

    private func readCurrentBill(from page: WKWebView, token: Int) async {
        var selectedMonthly = false
        var pending: SiliconPageReading?
        for _ in 0..<24 {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, token == revision else { return }
            if billingLoadFailed {
                billingStatus = "账单网页暂时加载失败，保留上次记录。"
                return
            }
            guard !page.isLoading, let url = page.url else { continue }
            if url.host == "account.siliconflow.cn" || url.path.hasPrefix("/login") {
                needsLogin = true
                billingStatus = "登录已过期，请重新登录并保存。"
                return
            }
            guard url == Self.billing || (Self.allowed(url) && url.host == Self.billing.host && url.path == Self.billing.path),
                  let raw = try? await page.evaluateJavaScript(SiliconPageReading.pageScript(selectMonthly: !selectedMonthly)) as? [String:Any],
                  !Task.isCancelled, token == revision, page.url == url else {
                pending = nil
                continue
            }
            if raw["selectedMonthly"] as? Bool == true { selectedMonthly = true }
            guard let bill = try? SiliconPageReading.currentBill(raw, url: url) else {
                pending = nil
                continue
            }
            if let pending, pending.value == bill.value, pending.period == bill.period {
                onReading?(bill)
                billingStatus = "本月账单已同步 · " + Date().formatted(date: .omitted, time: .shortened)
                return
            }
            pending = bill
        }
        billingStatus = "暂未读到无筛选的本月账单，保留上次记录。可打开官网核对。"
    }

    private func invalidateSync() {
        revision += 1
        restoreTask?.cancel()
        restoreTask = nil
        billingTask?.cancel()
        billingTask = nil
        billingWebView?.stopLoading()
        billingWebView = nil
        syncingBill = false
        needsLogin = false
        lastAttempt = nil
        lastAttemptMonth = nil
    }
    // Reads only the two financial regions observed on the official console.
    // It neither requests internal endpoints nor collects page storage or API keys.
    func capture() {
        let token = revision
        guard let url = web.url, Self.allowed(url), url.host == "cloud.siliconflow.cn" else {
            status = "登录已失效，请重新登录；此前缓存仍保留。"; return
        }
        web.evaluateJavaScript(SiliconPageReading.pageScript()) { [weak self] result, error in
            Task { @MainActor in
                guard let self, token == self.revision, self.web.url == url else { return }
                do {
                    guard error == nil, let raw = result as? [String:Any] else { throw APIProblem(message: "网页读取失败，保留缓存") }
                    let reading = try SiliconPageReading.parse(raw, url: url)
                    self.onReading?(reading)
                    self.status = "已缓存官网显示的" + (reading.kind == "balance" ? "余额" : (reading.period ?? "") + "账单金额") + " · " + Date().formatted(date: .omitted, time: .shortened)
                } catch { self.status = (error as? APIProblem)?.message ?? "页面无法识别，保留缓存" }
            }
        }
    }
    func forget() {
        do { try Vault.delete(Self.account) }
        catch { status = "钥匙串清除失败，请重试。"; return }
        invalidateSync()
        web.stopLoading()
        hasSavedSession = false; onForget?()
        let oldStore = dataStore
        web.navigationDelegate = nil; web.uiDelegate = nil
        dataStore = .nonPersistent()
        let c = WKWebViewConfiguration(); c.websiteDataStore = dataStore
        web = WKWebView(frame: .zero, configuration: c); web.navigationDelegate = self; web.uiDelegate = self
        window?.contentView = NSHostingView(rootView: SiliconLoginPage(model: self))
        let token = revision
        billingStatus = "保存登录后自动同步本月账单。"
        Task {
            await oldStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            guard token == revision else { return }
            web.load(URLRequest(url: Self.console))
            status = "本机登录会话已清除。"
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let target = navigationAction.targetFrame
        if webView === billingWebView, target == nil || target?.isMainFrame == true {
            let url = navigationAction.request.url
            let readOnly = navigationAction.request.httpMethod == "GET"
            decisionHandler(target != nil && Self.allowed(url) && readOnly ? .allow : .cancel)
            return
        }
        if target == nil || target?.isMainFrame == true {
            guard Self.allowed(navigationAction.request.url) else {
                status = "请使用官方控制台或账号登录页；此窗口不打开其他网站。"; decisionHandler(.cancel); return
            }
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if Self.allowed(navigationAction.request.url) { webView.load(navigationAction.request) }
        return nil
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { navigationFailed(webView) }
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { navigationFailed(webView) }
    }
    private func navigationFailed(_ page: WKWebView) {
        if page === billingWebView { billingLoadFailed = true }
        else if page === web { status = "官网暂时无法加载，请检查网络后重新打开。" }
    }
}
private struct SiliconLoginPage: View {
    @ObservedObject var model: SiliconWebLogin
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("硅基流动官网").font(.headline)
                Spacer()
                Toggle("记住登录（本机钥匙串）", isOn: $model.remember).toggleStyle(.checkbox)
                Button("保存登录") { model.saveLogin() }
                Button("同步本月账单") { model.syncCurrentBill(force: true) }.disabled(!model.hasSavedSession || model.syncingBill)
                Button("缓存当前账单") { model.capture() }
                Button("退出并清除登录") { model.forget() }
            }
            Text(model.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Text(model.billingStatus).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Text("应用运行时约每 30 分钟同步本月账单。读取余额或其他月份时，可用“缓存当前账单”。").font(.caption).foregroundStyle(.secondary)
            SiliconWebView(web: model.web)
        }.padding(14).frame(minWidth: 800, minHeight: 600)
    }
}
private struct SiliconWebView: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
