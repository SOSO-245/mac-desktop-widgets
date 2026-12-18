import AppKit
import SwiftUI
import WebKit

/// Isolated website session. Authentication is retained only in this app's Keychain.
/// No password, page storage, HTML, or cookie values are written to disk or logs.
@MainActor final class SiliconWebLogin: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    #if UNIFIED_DESK
    private(set) static var shared = SiliconWebLogin()
    var accessChanged: ((ConnectionAccess) -> Void)?
    var onLoginRequired: (() -> Void)?

    // A redirect through the account site is not enough to establish expiry.
    // Keep only the host and path between consecutive one-second observations.
    @MainActor struct LoginCheck {
        private var previous: String?
        private var count = 0

        mutating func confirmed(_ url: URL?, loading: Bool) -> Bool {
            guard !loading, let url, SiliconWebLogin.allowed(url),
                  url.host == "account.siliconflow.cn" || url.path == "/login" || url.path.hasPrefix("/login/") else {
                previous = nil
                count = 0
                return false
            }
            let location = (url.host ?? "") + url.path
            count = location == previous ? count + 1 : 1
            previous = location
            return count >= 3
        }
    }

    func requireLogin() {
        guard !needsLogin else { return }
        needsLogin = true
        hasSavedSession = false
        status = "请在官网重新登录，再选择“保存登录”或“仅本次使用”。"
        billingStatus = "网页登录已过期，已暂停自动读取。重新登录并确认后恢复同步。"
        onLoginRequired?()
    }

    func restoreHosted(_ value: String) async -> Bool {
        guard !needsLogin, !isTemporary else { return false }
        invalidateSync()
        return await restoreSession(savedValue: value)
    }

    /// Stop WebKit work without signing out or removing any saved login.
    func stopHosted() {
        onReading = nil
        onForget = nil
        onTemporary = nil
        suspended = nil
        accessChanged = nil
        onLoginRequired = nil
        invalidateSync()
        if let window {
            web.stopLoading()
            web.navigationDelegate = nil
            web.uiDelegate = nil
            window.contentView = nil
            window.close()
            self.window = nil
        }
        if Self.shared === self { Self.shared = SiliconWebLogin() }
    }
    #else
    static let shared = SiliconWebLogin()
    #endif
    static let account = "siliconflow.web.session.v1"
    private static let console = URL(string: "https://cloud.siliconflow.cn/")!
    private enum ReadingTarget: String, CaseIterable {
        case balance, bill
        var title: String { self == .balance ? "余额" : "本月账单" }
        var url: URL {
            let path = self == .balance ? "/me/expensebill" : "/me/bills"
            return URL(string: "https://cloud.siliconflow.cn" + path)!
        }
        func accepts(_ url: URL) -> Bool {
            self == .balance ? SiliconPageReading.isBalance(url) : SiliconPageReading.isBilling(url)
        }
    }
    static let hosts: Set<String> = ["cloud.siliconflow.cn", "account.siliconflow.cn"]
    @Published var status = "请在官方页面登录后点击“保存登录”。"
    @Published private(set) var billingStatus = "保存登录后自动同步余额和本月账单。"
    @Published private(set) var syncingBill = false
    @Published var remember = true
    @Published private(set) var hasSavedSession = false
    private var window: NSWindow?
    var onReading: ((SiliconPageReading) -> Void)?
    var onForget: (() -> Void)?
    var onTemporary: ((Bool) -> Void)?
    private struct SuspendedLogin {
        let store: WKWebsiteDataStore
        let available: Bool
        let expired: Bool
        let status: String
        let billing: String
    }
    private var suspended: SuspendedLogin?
    var isTemporary: Bool { suspended != nil }
    private var revision = 0
    private var restoreTask: Task<Bool, Never>?
    private var billingTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var billingWebView: WKWebView?
    private var billingLoadFailed = false
    private var activeTarget: ReadingTarget?
    private var summaries: [ReadingTarget: String] = [:]

    private func setSummary(_ target: ReadingTarget, _ detail: String) {
        summaries[target] = target.title + detail
        billingStatus = ReadingTarget.allCases.compactMap { summaries[$0] }.joined(separator: "  ·  ")
    }
    private var lastAttempt: Date?
    private var lastAttemptMonth: String?
    @Published private(set) var needsLogin = false
    var canSyncBill: Bool { hasSavedSession && !syncingBill && !needsLogin }
    private(set) lazy var dataStore = WKWebsiteDataStore.nonPersistent()
    // The user can switch accounts on the website before choosing how to
    // save. A background sync must never see that unconfirmed login.
    private(set) lazy var web = makeBrowser()
    private func makeBrowser() -> WKWebView {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = self; v.uiDelegate = self
        return v
    }
    private func resetBrowser() {
        guard let window else { return }
        web.stopLoading()
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web = makeBrowser()
        window.contentView = NSHostingView(rootView: SiliconLoginPage(model: self))
        let token = revision
        Task { [weak self] in
            guard let self, token == self.revision else { return }
            await self.restoreAndOpen()
        }
    }
    static func allowed(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == "https" && hosts.contains(url.host ?? "") && (url.port == nil || url.port == 443)
            && url.user == nil && url.password == nil
    }
    private override init() { super.init() }

    private enum BillStage: String {
        case started, loaded, home, retried, probe, timeout, failed, auth, ok, paused, noSession
    }

    private func report(_ stage: BillStage, _ probe: SiliconBillProbe? = nil) {
        guard CommandLine.arguments.contains("--report-ready") else { return }
        print("silicon-" + (activeTarget?.rawValue ?? "sync") + " " + stage.rawValue + (probe.map { " " + $0.summary } ?? ""))
        fflush(stdout)
    }
    func show() {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 800), styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
            w.title = "硅基流动 · 官方登录与账单"; w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SiliconLoginPage(model: self)); w.center(); window = w
            let token = revision
            Task { [weak self] in
                guard let self, token == self.revision else { return }
                await self.restoreAndOpen()
            }
        }
        NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil)
    }
    private func restoreAndOpen() async {
        let token = revision
        let restored = await restoreSession()
        guard token == revision else { return }
        if restored {
            let cookies = await dataStore.httpCookieStore.allCookies()
            guard token == revision else { return }
            for cookie in cookies where Self.isSessionCookie(cookie) {
                await web.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
                guard token == revision else { return }
            }
            status = isTemporary ? "正在使用本次登录。" : "已恢复本机登录。若官网要求验证，请重新登录。"
        }
        web.load(URLRequest(url: Self.console))
    }
    private func restoreSession(savedValue: String? = nil) async -> Bool {
        guard !needsLogin else { return false }
        if hasSavedSession { return true }
        if let restoreTask { return await restoreTask.value }
        #if UNIFIED_DESK
        guard savedValue != nil else { return false }
        #endif
        let token = revision
        let task = Task { [weak self] in
            guard !Task.isCancelled, self?.revision == token else { return false }
            do {
                #if UNIFIED_DESK
                let saved = savedValue
                #else
                let saved = try Vault.read(Self.account)
                #endif
                guard let saved, let data = Data(base64Encoded: saved),
                      let rows = try PropertyListSerialization.propertyList(from: data, format: nil) as? [[String:Any]]
                else { return false }
                var restored = false
                for row in rows {
                    guard !Task.isCancelled, self?.revision == token else { return false }
                    let props = Dictionary(uniqueKeysWithValues: row.map { (HTTPCookiePropertyKey(rawValue: $0.key), $0.value) })
                    if let cookie = HTTPCookie(properties: props), Self.isSessionCookie(cookie),
                       let cookieStore = self?.dataStore.httpCookieStore {
                        await cookieStore.setCookie(cookie)
                        restored = true
                    }
                }
                guard !Task.isCancelled, let self, self.revision == token else { return false }
                self.hasSavedSession = restored
                if !restored {
                    #if UNIFIED_DESK
                    self.requireLogin()
                    #else
                    self.billingStatus = "登录已过期，请重新登录并保存。"
                    #endif
                }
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
    private static func sessionRows(_ cookies: [HTTPCookie]) -> [[String:Any]] {
        cookies.filter(Self.isSessionCookie).compactMap { cookie in
            cookie.properties.map { Dictionary(uniqueKeysWithValues: $0.map { ($0.key.rawValue, $0.value) }) }
        }
    }

    private func activateTemporary(using store: WKWebsiteDataStore) {
        if suspended == nil {
            suspended = SuspendedLogin(store: dataStore, available: hasSavedSession, expired: needsLogin,
                                       status: status, billing: syncingBill ? "已恢复原登录，可重新同步。" : billingStatus)
        }
        invalidateSync()
        dataStore = store
        hasSavedSession = true
        onTemporary?(true)
        status = "仅本次使用。结束登录、关闭卡片或退出应用后恢复原连接。"
    }

    private func activateSaved(using store: WKWebsiteDataStore, changed: Bool) {
        invalidateSync()
        dataStore = store
        if isTemporary {
            suspended = nil
            onTemporary?(false)
        }
        if changed { onForget?() }
        hasSavedSession = true
        #if UNIFIED_DESK
        accessChanged?(.ready)
        #endif
        status = "已保存登录，正在同步余额和本月账单。"
    }

    func saveLogin() {
        guard let url = web.url, SiliconPageReading.isConsole(url),
              url.path != "/login", !url.path.hasPrefix("/login/") else {
            status = "请先完成登录，进入官方控制台后再保存。"; return
        }
        let token = revision
        let persist = remember
        Task {
            let page = web
            let valid = { self.revision == token && self.remember == persist && page.url == url }
            // Check the signed-in console navigation. No page contents are returned.
            let verified = try? await page.evaluateJavaScript(#"""
            (() => location.origin === 'https://cloud.siliconflow.cn' &&
                [...document.querySelectorAll('a[href]')].some(e => e.origin === location.origin &&
                    !e.username && !e.password && e.pathname.replace(/\/$/, '') === '/me/bills' &&
                    ((e.getClientRects().length && getComputedStyle(e).visibility === 'visible') ||
                     !!e.closest('nav,aside,[role="navigation"],[role="menu"]'))))()
            """#)
            guard valid() else { return }
            guard verified as? Bool == true else { status = "请先登录并等待控制台加载完成。"; return }
            let cookies = await page.configuration.websiteDataStore.httpCookieStore.allCookies()
            guard valid() else { return }
            let session = cookies.filter(Self.isSessionCookie)
            guard !session.isEmpty else { status = "尚未发现安全登录会话，请完成登录后重试。"; return }
            let reader = WKWebsiteDataStore.nonPersistent()
            for cookie in session {
                await reader.httpCookieStore.setCookie(cookie)
                guard valid() else { return }
            }
            guard persist else {
                activateTemporary(using: reader)
                syncCurrentBill(force: true)
                return
            }
            let rows = Self.sessionRows(session)
            guard rows.count == session.count else { status = "登录会话不完整，请重新登录。"; return }
            do {
                let data = try PropertyListSerialization.data(fromPropertyList: rows, format: .binary, options: 0)
                let encoded = data.base64EncodedString()
                let changed: Bool
                if let previous = try Vault.read(Self.account), let old = Data(base64Encoded: previous),
                   let oldRows = try PropertyListSerialization.propertyList(from: old, format: nil) as? [[String:Any]],
                   Self.sessionIdentity(oldRows) == Self.sessionIdentity(rows) { changed = false }
                else { changed = true }
                try Vault.save(encoded, account: Self.account)
                activateSaved(using: reader, changed: changed)
                syncCurrentBill(force: true)
            } catch { status = "登录保存失败，请检查钥匙串授权。" }
        }
    }

    func syncCurrentBill(force: Bool = false) {
        startSync(force: force, targets: ReadingTarget.allCases, retry: false)
    }

    private func releaseReader() {
        billingWebView?.navigationDelegate = nil
        billingWebView?.stopLoading()
        billingWebView = nil
        activeTarget = nil
    }

    private func startSync(force: Bool, targets: [ReadingTarget], retry: Bool) {
        guard billingTask == nil else { return }
        guard !needsLogin else { report(.paused); return }
        let now = Date()
        let month = SiliconPageReading.currentMonth(at: now)
        if !force, lastAttemptMonth == month, let lastAttempt,
           now.timeIntervalSince(lastAttempt) < 30 * 60 { return }
        retryTask?.cancel()
        retryTask = nil
        let token = revision
        billingTask = Task { [weak self] in
            guard let self, !Task.isCancelled, self.revision == token else { return }
            defer {
                if token == revision {
                    releaseReader()
                    billingTask = nil
                    syncingBill = false
                }
            }
            let restored = await restoreSession()
            guard !Task.isCancelled, token == revision else { return }
            guard restored else { report(needsLogin ? .paused : .noSession); return }
            if !retry {
                lastAttempt = now
                lastAttemptMonth = month
                summaries.removeAll()
            }
            syncingBill = true
            var failed = [ReadingTarget]()
            // Read each page separately. Never keep two bill readers alive,
            // navigate the user's login window, or retry an already successful page.
            for target in targets {
                guard !Task.isCancelled, !needsLogin, revision == token else { return }
                activeTarget = target
                report(retry ? .retried : .started)
                setSummary(target, "同步中…")
                let shouldRetry = await read(target, token: token, retry: retry)
                guard !Task.isCancelled, token == revision else { return }
                releaseReader()
                if needsLogin { return }
                if shouldRetry { failed.append(target) }
            }
            guard !failed.isEmpty, !retry, !Task.isCancelled, !needsLogin, token == revision else { return }
            // Release this WebKit page before retrying. A manual sync, logout
            // or card shutdown cancels the single pending retry.
            billingStatus += " 稍后自动重试一次。"
            retryTask = Task { [weak self, failed] in
                try? await Task.sleep(for: .seconds(20))
                guard !Task.isCancelled, let self, token == self.revision, !self.needsLogin else { return }
                self.retryTask = nil
                self.startSync(force: true, targets: failed, retry: true)
            }
        }
    }

    private func read(_ target: ReadingTarget, token: Int, retry: Bool) async -> Bool {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.preferences.inactiveSchedulingPolicy = .none
        // Reuse the single failed-target retry for the desktop layout.
        // Never keep a second reader or relax the two matching sample checks.
        let viewport = SiliconBillCheck.viewport(retry: retry)
        let page = WKWebView(frame: NSRect(origin: .zero, size: viewport), configuration: configuration)
        billingLoadFailed = false
        page.navigationDelegate = self
        billingWebView = page
        page.load(URLRequest(url: target.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
        var check = SiliconBillCheck()
        var previous: SiliconBillProbe?
        var hovered = false
        var expectNewTooltip = false
        var lastPage: URL?
        #if UNIFIED_DESK
        var loginCheck = LoginCheck()
        #endif
        for tick in 0..<24 {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, token == revision else { return false }
            if billingLoadFailed {
                setSummary(target, "网页加载失败，保留上次记录")
                report(.failed)
                return true
            }
            #if UNIFIED_DESK
            if loginCheck.confirmed(page.url, loading: page.isLoading) {
                requireLogin()
                report(.auth)
                return false
            }
            #endif
            // A slow auxiliary resource can keep isLoading true even after
            // the balance tab is interactive. The script independently checks
            // origin, route, DOM readiness, busy state and account navigation.
            guard let url = page.url, !page.isLoading || (target == .balance && target.accepts(url)) else {
                _ = check.confirms(nil)
                lastPage = nil
                continue
            }
            #if !UNIFIED_DESK
            if url.host == "account.siliconflow.cn" || url.path.hasPrefix("/login") {
                needsLogin = true
                billingStatus = "登录已过期，请重新登录并保存。"
                report(.auth)
                return false
            }
            #endif
            if lastPage != url {
                hovered = false
                expectNewTooltip = false
                lastPage = url
                _ = check.confirms(nil)
            }
            if check.reenterIfHome(url) {
                report(.home)
                page.load(URLRequest(url: target.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20))
                continue
            }
            var probe = SiliconBillProbe(phase: .route)
            var bill: SiliconPageReading?
            if target.accepts(url) {
                let script = SiliconPageReading.pageScript(selectMonthly: target == .bill && check.maySelect(at: tick),
                                                           openMonthly: target == .bill && check.mayOpen(at: tick),
                                                           hoverBalance: target == .balance && !hovered,
                                                           expectNewTooltip: expectNewTooltip)
                let response = try? await page.evaluateJavaScript(script)
                guard !Task.isCancelled, token == revision else { return false }
                if let raw = response as? [String:Any], page.url == url, !page.isLoading || target == .balance {
                    probe = SiliconBillProbe(raw)
                    if raw["openedMonthly"] as? Bool == true { check.opened(at: tick) }
                    if raw["selectedMonthly"] as? Bool == true { check.selected(at: tick) }
                    if target == .balance {
                        if raw["hoveredBalance"] as? Bool == true {
                            hovered = true
                            expectNewTooltip = (raw["tooltips"] as? Int) == 0
                        }
                        bill = try? SiliconPageReading.currentBalance(raw, url: url)
                    } else {
                        bill = try? SiliconPageReading.currentBill(raw, url: url)
                    }
                    if bill == nil, probe.phase == .sample {
                        let valid = try? SiliconPageReading.parse(raw, url: url)
                        probe = SiliconBillProbe(raw, phase: valid == nil || target == .balance ? .amount : .wrongMonth)
                    }
                } else {
                    probe = SiliconBillProbe(phase: .script)
                }
            }
            if probe != previous {
                report(.probe, probe)
                previous = probe
            }
            if check.confirms(bill), let bill {
                onReading?(bill)
                setSummary(target, "已同步 " + Date().formatted(date: .omitted, time: .shortened))
                report(.ok)
                return false
            }
        }
        let detail = target == .balance ? "未取得唯一完整的余额" : (previous?.hint ?? "账单加载超时")
        setSummary(target, "未更新（" + detail + "），保留上次记录")
        report(.timeout, previous)
        return true
    }

    private func invalidateSync() {
        revision += 1
        restoreTask?.cancel()
        restoreTask = nil
        billingTask?.cancel()
        billingTask = nil
        retryTask?.cancel()
        retryTask = nil
        releaseReader()
        summaries.removeAll()
        syncingBill = false
        needsLogin = false
        lastAttempt = nil
        lastAttemptMonth = nil
    }
    // Reads only the two financial regions observed on the official console.
    // It neither requests internal endpoints nor collects page storage or API keys.
    private func browserMatchesReader() async -> Bool {
        guard hasSavedSession, !needsLogin, remember || isTemporary else { return false }
        let browser = await web.configuration.websiteDataStore.httpCookieStore.allCookies()
        let active = await dataStore.httpCookieStore.allCookies()
        let id = Self.sessionIdentity(Self.sessionRows(browser))
        return !id.isEmpty && id == Self.sessionIdentity(Self.sessionRows(active))
    }

    func capture() {
        let token = revision
        guard let url = web.url, SiliconPageReading.isConsole(url) else {
            status = "登录已失效，请重新登录；此前缓存仍保留。"; return
        }
        Task { [weak self] in
            guard let self else { return }
            var check = SiliconBillCheck()
            do {
                for i in 0..<2 {
                    if i > 0 { try await Task.sleep(for: .seconds(1)) }
                    guard token == revision, web.url == url, !web.isLoading else { return }
                    let raw = try await web.evaluateJavaScript(SiliconPageReading.pageScript()) as? [String:Any]
                    guard token == revision, web.url == url, !web.isLoading, let raw else { return }
                    let reading = try SiliconPageReading.parse(raw, url: url)
                    if check.confirms(reading) {
                        let matches = await browserMatchesReader()
                        guard token == revision, web.url == url, !web.isLoading else { return }
                        guard matches else {
                            status = "请先确认当前账号，选择“保存登录”或“仅本次使用”。"
                            return
                        }
                        onReading?(reading)
                        status = "已缓存官网显示的" + (reading.kind == "balance" ? "余额" : (reading.period ?? "") + "账单金额") + " · " + Date().formatted(date: .omitted, time: .shortened)
                        return
                    }
                }
                status = "两次读取结果不一致，请待页面稳定后再缓存。"
            } catch {
                guard token == revision else { return }
                status = (error as? APIProblem)?.message ?? "页面无法识别，保留缓存"
            }
        }
    }
    func forget() {
        if let previous = suspended {
            invalidateSync()
            suspended = nil
            dataStore = previous.store
            hasSavedSession = previous.available
            needsLogin = previous.expired
            status = previous.status
            billingStatus = previous.billing
            onTemporary?(false)
            resetBrowser()
            return
        }
        do { try Vault.delete(Self.account) }
        catch { status = "钥匙串清除失败，请重试。"; return }
        invalidateSync()
        hasSavedSession = false
        onForget?()
        #if UNIFIED_DESK
        accessChanged?(.missing)
        #endif
        dataStore = .nonPersistent()
        billingStatus = "保存登录后自动同步余额和本月账单。"
        status = "本机登录会话已清除。"
        resetBrowser()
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
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if webView === billingWebView { report(.loaded) }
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
                Button(model.remember ? "保存登录" : "仅本次使用") { model.saveLogin() }
                Button("同步余额和本月账单") { model.syncCurrentBill(force: true) }.disabled(!model.canSyncBill)
                Button("缓存当前账单") { model.capture() }
                Button(model.isTemporary ? "结束本次登录" : "退出并清除登录") { model.forget() }
            }
            if model.isTemporary {
                Text("本次登录的余额和账单仅保留在内存中，原钥匙串和原缓存均保留。").font(.callout).foregroundStyle(.orange)
            }
            Text(model.status).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Text(model.billingStatus).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            Text("应用运行时约每 30 分钟同步余额和本月账单。手动核对余额或其他月份时，可用“缓存当前账单”。").font(.caption).foregroundStyle(.secondary)
            SiliconWebView(web: model.web)
        }.padding(14).frame(minWidth: 800, minHeight: 600)
    }
}
private struct SiliconWebView: NSViewRepresentable {
    let web: WKWebView
    func makeNSView(context: Context) -> WKWebView { web }
    func updateNSView(_ view: WKWebView, context: Context) {}
}
