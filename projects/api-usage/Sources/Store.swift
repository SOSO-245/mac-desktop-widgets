import AppKit
import SwiftUI
import Security
#if UNIFIED_DESK
import LocalAuthentication
#endif

struct Vault {
    #if UNIFIED_DESK
    static let service = "local.homeatlas.DesktopSuite.APIUsage"
    #else
    static let service = "local.homeatlas.APIUsage"
    #endif
    static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }
    static func read(_ account: String) throws -> String? {
        var q = query(account); q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var data: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &data)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess, let d = data as? Data, let key = String(data: d, encoding: .utf8) else { throw APIProblem(message: "钥匙串未允许读取，请在系统提示中允许") }
        return key
    }
    #if UNIFIED_DESK
    /// Automatic reads never fall through to an interactive login-keychain data query.
    /// SecItem.h warns that legacy items can still ask for UI despite a no-UI flag.
    static func hostedRead(_ account: String, interactive: Bool) -> ConnectionRead {
        var q = query(account)
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        let context = LAContext()
        context.interactionNotAllowed = !interactive
        q[kSecUseAuthenticationContext as String] = context
        if !interactive { q[kSecUseDataProtectionKeychain as String] = true }
        q[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(q as CFDictionary, &value)
        if result == errSecSuccess {
            guard let data = value as? Data, let key = String(data: data, encoding: .utf8), !key.isEmpty
                else { return .state(.invalid) }
            return .data(key)
        }
        guard !interactive, result == errSecItemNotFound || result == errSecMissingEntitlement else {
            return .failure(result, interactive: interactive)
        }
        // Ask only for a match, never for a secret or even an attribute dictionary.
        q[kSecUseDataProtectionKeychain as String] = nil
        q[kSecReturnData as String] = nil
        let found = SecItemCopyMatching(q as CFDictionary, nil)
        return found == errSecSuccess ? .state(.locked) : .failure(found, interactive: false)
    }
    #endif

    static func save(_ key: String, account: String) throws {
        let q = query(account)
        let value = [kSecValueData as String: Data(key.utf8)]
        let updated = SecItemUpdate(q as CFDictionary, value as CFDictionary)
        if updated == errSecSuccess { return }
        guard updated == errSecItemNotFound else { throw APIProblem(message: "钥匙串保存失败（\(updated)）") }
        var add = q; add[kSecValueData as String] = Data(key.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let s = SecItemAdd(add as CFDictionary, nil)
        guard s == errSecSuccess else { throw APIProblem(message: "钥匙串保存失败（\(s)）") }
    }
    static func delete(_ account: String) throws {
        let s = SecItemDelete(query(account) as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw APIProblem(message: "钥匙串删除失败") }
    }
}
@MainActor final class Store: ObservableObject {
    @Published var snapshot = Snapshot()
    @Published var errors: [String: String] = [:]
    @Published var refreshing = false
    @Published var hasOpenAI = false
    @Published var hasDeepSeek = false
    @Published var gemini = GeminiCache()
    @Published var googleRefreshing = false
    @Published var googleAuthorizing = false
    @Published var focusGemini = false
    @Published var googleBlock: APIProblem.GoogleBlock? {
        didSet { if oldValue != googleBlock { resetGoogleTimer() } }
    }
    @Published var googleVerified = false
    var googleConnection: GoogleConnection? {
        didSet {
            googleVerified = false
            googleBlock = nil
            #if UNIFIED_DESK
            if hostedActive { access[.google] = googleConnection == nil ? .missing : .ready }
            resetGoogleTimer()
            #endif
        }
    }
    var googleAuthorizationTask: Task<Void, Never>?
    var googleUsageTask: Task<Void, Never>?
    var lastGoogleAttempt: Date?
    var geminiCacheURL: URL { cache.deletingLastPathComponent().appendingPathComponent("gemini.json") }
    @Published var message = ""
    let defaults: UserDefaults
    @Published var displayCurrency: DisplayCurrency
    #if UNIFIED_DESK
    @Published var menuMetrics: [APIMetric]
    @Published var smallMetric: APIMetric
    #endif
    var onChange: (() -> Void)?
    private var keys: [String: String] = [:]
    // persist() always encodes snapshot, even when unrelated providers refresh.
    // Keep all amounts for a temporary login out of that snapshot.
    @Published private(set) var temporarySilicon: Snapshot?
    var displayedSilicon: Snapshot { temporarySilicon ?? snapshot }
    private var generation = 0
    private var timer: Timer?
    #if !UNIFIED_DESK
    private var studioImportTimer: Timer?
    #endif
    private var googleTimer: Timer?
    #if UNIFIED_DESK
    private let studioWatcher = StudioImportWatcher()
    private var hostedActive = false
    private var previousSiliconAccess: ConnectionAccess?
    static let siliconLoginKey = "hostedSiliconRequiresLogin"
    @Published private(set) var siliconNeedsLogin = false
    @Published private(set) var access: [APIProvider: ConnectionAccess] = [:]
    @Published private(set) var checkingAccess = false
    private var accessTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var lastCache: Data?
    private var activeClient: APIClient?
    private var client: APIClient {
        if let activeClient { return activeClient }
        let current = APIClient()
        activeClient = current
        return current
    }
    #else
    private let client = APIClient()
    #endif
    private let cache: URL
    @Published var creditSchedule=CreditSchedule()
    let preview: Bool
    init(preview: Bool = false, dataFolder: URL? = nil, defaults: UserDefaults = .standard) {
        self.preview = preview
        self.defaults = defaults
        displayCurrency = DisplayCurrency(defaults: defaults)
        #if UNIFIED_DESK
        menuMetrics = APIMetric.menu(in: defaults)
        smallMetric = APIMetric.small(in: defaults)
        #endif
        #if UNIFIED_DESK
        let folderName = "DesktopSuite/APIUsageCard"
        #else
        let folderName = "APIUsageCard"
        #endif
        let folder = dataFolder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(folderName)
        cache = folder.appendingPathComponent("cache.json")
        if preview {
            creditSchedule=CreditSchedule();creditSchedule.startDay=7;creditSchedule.regularUSD="100"
            snapshot.costs = Record(value: ["USD": Decimal(string: "12.48")!], date: Date(), period: creditSchedule.period().id)
            snapshot.costHistory = Record(value: [0.2,0.38,0.3,0.66,0.48,0.92,0.7,1.18,0.91,1.45,1.12,1.8].enumerated().map { CostPoint(day: creditSchedule.period().start.addingTimeInterval(Double($0.offset)*86400), currency: "USD", amount: Decimal($0.element)) }, date: Date(), period: creditSchedule.period().id)
            snapshot.usage = Record(value: Usage(input: 1_820_000, output: 348_000, requests: 1264), date: Date(), period: creditSchedule.period().id)
            snapshot.balances = Record(value: [Balance(currency: "CNY", total: 86.42, granted: 6.42, topped: 80)], date: Date(), period: nil)
            let samples: [Int64] = [0,0,2,0,3,0,1,0,2,0,3,0,1,0,3,12,36,210,71,19,8,3,0,2]
            snapshot.hourly = Record(value: samples.enumerated().map { UsagePoint(date: Date().addingTimeInterval(Double($0.offset - 23)*3600), tokens: $0.element*1000, requests: $0.element) }, date: Date(), period: nil)
            snapshot.weekly = Record(value: [40,75,62,120,85,240,95].enumerated().map { UsagePoint(date: Date().addingTimeInterval(Double($0.offset - 6)*86400), tokens: Int64($0.element)*10000, requests: Int64($0.element)) }, date: Date(), period: nil)
            snapshot.siliconBalance = Record(value: SiliconAmount(amount: 95.20,currency: "CNY"),date: Date(),period: nil)
            snapshot.siliconMonthly = Record(value: SiliconAmount(amount: 4.25,currency: "CNY"),date: Date(),period: SiliconPageReading.currentMonth())
            gemini = .sample()
            if CommandLine.arguments.contains("--preview-debit") {
                gemini.prepaidReference = gemini.balance?.value
                gemini.grant?.value = GeminiBalance(amount: 0, currency: "JPY")
                gemini.balance?.value = GeminiBalance(amount: 3000, currency: "JPY")
            }
            hasOpenAI = true; hasDeepSeek = true
            return
        }
        if let data=defaults.data(forKey:"openaiCreditSchedule"),let saved=try? JSONDecoder().decode(CreditSchedule.self,from:data),saved.valid {creditSchedule=saved}
        if let d = try? Data(contentsOf: cache), let s = try? JSONDecoder().decode(Snapshot.self, from: d) {
            snapshot = s
            #if UNIFIED_DESK
            lastCache = try? stableEncoding(s)
            #endif
        }
        if let d = try? Data(contentsOf: geminiCacheURL), let saved = try? JSONDecoder().decode(GeminiCache.self, from: d) { gemini = saved }
        expireMonth()
    }
    func start() {
        guard !preview else { return }
        #if UNIFIED_DESK
        guard !hostedActive else { return }
        hostedActive = true
        studioWatcher.start(folder: cache.deletingLastPathComponent()) { [weak self] in
            guard let self, self.hostedActive else { return }
            self.checkStudioImport()
        }
        #else
        // Only this application's own explicitly saved connections are read.
        for p in ["openai", "deepseek"] {
            do { keys[p] = try Vault.read(p) }
            catch { errors[p] = error.localizedDescription }
        }
        hasOpenAI = keys["openai"] != nil; hasDeepSeek = keys["deepseek"] != nil
        loadGoogleConnection()
        #endif
        checkStudioImport()
        #if !UNIFIED_DESK
        studioImportTimer?.invalidate()
        studioImportTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkStudioImport() }
        }
        resetGoogleTimer()
        #endif
        SiliconWebLogin.shared.onTemporary = { [weak self] active in
            guard let self else { return }
            #if UNIFIED_DESK
            guard self.hostedActive else { return }
            if active {
                if self.temporarySilicon == nil {
                    let prior = self.access[.silicon] ?? .missing
                    self.previousSiliconAccess = prior == .checking ? .locked : prior
                }
                self.siliconNeedsLogin = false
                self.access[.silicon] = .ready
            } else {
                self.siliconNeedsLogin = self.defaults.bool(forKey: Self.siliconLoginKey)
                self.access[.silicon] = self.siliconNeedsLogin ? .paused : (self.previousSiliconAccess ?? .missing)
                self.previousSiliconAccess = nil
            }
            #endif
            self.temporarySilicon = active ? Snapshot() : nil
            self.onChange?()
        }
        SiliconWebLogin.shared.onReading = { [weak self] reading in
            guard let self else { return }
            if self.temporarySilicon != nil {
                self.temporarySilicon?.recordSilicon(reading)
            } else {
                self.snapshot.recordSilicon(reading)
                self.persist()
            }
            self.onChange?()
        }
        SiliconWebLogin.shared.onForget = { [weak self] in
            self?.snapshot.siliconBalance = nil; self?.snapshot.siliconMonthly = nil
            self?.snapshot.siliconOtherMonth = nil
            self?.persist(); self?.onChange?()
        }
        schedule()
        #if UNIFIED_DESK
        let silicon = SiliconWebLogin.shared
        siliconNeedsLogin = defaults.bool(forKey: Self.siliconLoginKey)
        if siliconNeedsLogin { silicon.requireLogin() }
        silicon.onLoginRequired = { [weak self] in
            guard let self, self.hostedActive else { return }
            self.siliconNeedsLogin = true
            if self.temporarySilicon == nil {
                self.defaults.set(true, forKey: Self.siliconLoginKey)
            } else {
                self.access[.silicon] = .paused
            }
            self.onChange?()
            if !self.checkingAccess && CommandLine.arguments.contains("--report-ready") {
                print("silicon-web loginRequired")
                fflush(stdout)
            }
        }
        silicon.accessChanged = { [weak self] value in
            guard let self, self.hostedActive else { return }
            // Only explicit save/forget actions can retire the stale session.
            if value == .ready || value == .missing {
                self.siliconNeedsLogin = false
                self.defaults.removeObject(forKey: Self.siliconLoginKey)
            }
            self.setAccess(value, for: .silicon)
            self.onChange?()
        }
        readConnections()
        #else
        requestRefresh()
        #endif
    }
    #if UNIFIED_DESK
    var hasRecoverableGoogleCache: Bool {
        defaults.object(forKey: "googleMonitoringEnabled") == nil && gemini.connectionID != nil
            && gemini.project.map(GoogleMonitoring.validProject) == true
    }
    func shouldRestore(_ provider: APIProvider) -> Bool {
        guard !preview, defaults.bool(forKey: provider.resumeKey) else { return false }
        if provider == .silicon && (siliconNeedsLogin || temporarySilicon != nil) { return false }
        return provider != .google || defaults.bool(forKey: "googleMonitoringEnabled")
    }

    private func setAccess(_ state: ConnectionAccess, for provider: APIProvider) {
        access[provider] = state
        if state != .ready && state != .paused && defaults.bool(forKey: provider.resumeKey) {
            defaults.removeObject(forKey: provider.resumeKey)
        }
    }

    var accessReport: [String] {
        let states = APIProvider.allCases.map { provider in
            provider.rawValue + "-access " + String(describing: access[provider] ?? .missing)
        }
        return siliconNeedsLogin ? states + ["silicon-web loginRequired"] : states
    }

    var googleAccessHint: String? {
        guard !preview, googleConnection == nil else { return nil }
        switch access[.google] {
        case .checking: return "检查授权中"
        case .locked: return "需授权"
        case .denied: return "授权未完成"
        case .unavailable: return "钥匙串不可用"
        case .invalid: return "请重新连接"
        case .missing where defaults.bool(forKey: "googleMonitoringEnabled"): return "未找到授权"
        default: return nil
        }
    }

    func reauthorize(_ provider: APIProvider) {
        guard access[provider]?.retry == true, !googleAuthorizing, provider == .google || !refreshing else { return }
        readConnections(requested: provider)
    }

    private func readConnections(requested: APIProvider? = nil) {
        guard hostedActive, !preview, !checkingAccess else { return }
        checkingAccess = true
        let selected = (requested.map { [$0] } ?? APIProvider.allCases).filter {
            $0 != .silicon || temporarySilicon == nil
        }
        for provider in selected { access[provider] = .checking }
        accessTask = Task { [weak self] in
            for provider in selected {
                guard !Task.isCancelled else { return }
                if provider == .silicon, self?.access[.silicon] != .checking { continue }
                if provider == .silicon, self?.siliconNeedsLogin == true {
                    self?.setAccess(.paused, for: provider)
                    continue
                }
                if provider == .google && self?.defaults.bool(forKey: "googleMonitoringEnabled") != true {
                    if self?.hasRecoverableGoogleCache != true {
                        self?.setAccess(.missing, for: .google)
                        continue
                    }
                    // A bound cache is only evidence for offering a manual recovery.
                    if requested != .google {
                        self?.setAccess(.locked, for: .google)
                        continue
                    }
                }
                let account = provider.account
                // A manual retry is scoped to one provider. At launch only a locked
                // item with explicit permission may trigger one interactive read.
                var result = await Task.detached(priority: requested == nil ? .utility : .userInitiated) {
                    Vault.hostedRead(account, interactive: requested != nil)
                }.value
                guard !Task.isCancelled, let self, self.hostedActive else { return }
                guard self.access[provider] == .checking else { continue }
                if requested == nil, case .state(.locked) = result, self.shouldRestore(provider) {
                    result = await Task.detached(priority: .userInitiated) {
                        Vault.hostedRead(account, interactive: true)
                    }.value
                    guard !Task.isCancelled, self.hostedActive else { return }
                    guard self.access[provider] == .checking else { continue }
                    if !self.shouldRestore(provider) { result = .state(.locked) }
                }
                switch result {
                case .state(let state):
                    self.setAccess(state, for: provider)
                case .data(let value):
                    let valid = await self.restoreConnection(provider, value: value)
                    guard !Task.isCancelled, self.hostedActive else { return }
                    if provider == .silicon && self.access[.silicon] != .checking { continue }
                    self.setAccess(valid ? .ready : .invalid, for: provider)
                }
            }
            guard let self, self.hostedActive, !Task.isCancelled else { return }
            if requested == nil && CommandLine.arguments.contains("--report-ready") {
                // Only fixed state codes. Do not report keys, projects, balances or URLs.
                for state in self.accessReport { print(state) }
                fflush(stdout)
            }
            self.accessTask = nil
            self.checkingAccess = false
            self.onChange?()
            if requested == .google {
                // Google has a dedicated task. A busy or throttled OpenAI request
                // must not block a retry or start an unrelated account refresh.
                if self.access[.google] == .ready { self.refreshGoogle(force: true) }
            } else if requested == nil || requested.flatMap({ self.access[$0] }) == .ready {
                self.requestRefresh()
            }
        }
    }

    private func restoreConnection(_ provider: APIProvider, value: String) async -> Bool {
        switch provider {
        case .openai, .deepseek:
            guard !value.isEmpty, !value.contains(where: { $0.isWhitespace }) else { return false }
            keys[provider.rawValue] = value
            hasOpenAI = keys["openai"] != nil
            hasDeepSeek = keys["deepseek"] != nil
            errors[provider.rawValue] = nil
        case .google:
            guard let connection = try? JSONDecoder().decode(GoogleConnection.self, from: Data(value.utf8)),
                  GoogleMonitoring.validProject(connection.project),
                  connection.service != nil || connection.credential != nil else { return false }
            if hasRecoverableGoogleCache {
                guard gemini.connectionID == connection.id, gemini.project == connection.project else { return false }
                defaults.set(true, forKey: "googleMonitoringEnabled")
            }
            googleConnection = connection
            gemini.select(connection)
            errors["googleAuth"] = nil
        case .silicon:
            let restored = await SiliconWebLogin.shared.restoreHosted(value)
            // A decoded, expired browser session is still a successful keychain read.
            return restored || siliconNeedsLogin
        }
        return true
    }

    func stopHosted() {
        guard hostedActive else { return }
        hostedActive = false
        accessTask?.cancel()
        accessTask = nil
        checkingAccess = false
        generation += 1
        onChange = nil
        timer?.invalidate(); timer = nil
        studioWatcher.stop()
        googleTimer?.invalidate(); googleTimer = nil
        refreshTask?.cancel(); refreshTask = nil
        googleAuthorizationTask?.cancel(); googleAuthorizationTask = nil
        googleUsageTask?.cancel(); googleUsageTask = nil
        googleConnection = nil
        activeClient?.session.invalidateAndCancel()
        activeClient = nil
        keys.removeAll()
        SiliconWebLogin.shared.stopHosted()
        temporarySilicon = nil
        previousSiliconAccess = nil
    }

    private func stableEncoding(_ value: Snapshot) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(value)
    }
    #endif

    private func resetGoogleTimer() {
        googleTimer?.invalidate()
        googleTimer = nil
        guard googleBlock == nil else { return }
        #if UNIFIED_DESK
        guard hostedActive, googleConnection != nil else { return }
        #endif
        googleTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshGoogle(force: false) }
        }
    }

    func requestRefresh(manual: Bool = false) {
        #if UNIFIED_DESK
        guard hostedActive, !preview, !checkingAccess, refreshTask == nil else { return }
        refreshTask = Task { [weak self] in
            guard let self, self.hostedActive, !Task.isCancelled else { return }
            defer { self.refreshTask = nil }
            await self.refresh(manual: manual)
        }
        #else
        Task { await refresh(manual: manual) }
        #endif
    }
    func schedule() {
        #if UNIFIED_DESK
        guard hostedActive else { return }
        #endif
        timer?.invalidate()
        let minutes = defaults.integer(forKey: "interval")
        timer = Timer.scheduledTimer(withTimeInterval: Double([1,5,15,30].contains(minutes) ? minutes : 5) * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.requestRefresh() }
        }
    }
    func expireMonth() {
        let id = creditSchedule.period().id
        if snapshot.costs?.period != id { snapshot.costs = nil }
        if snapshot.costHistory?.period != id { snapshot.costHistory = nil }
        if snapshot.usage?.period != id { snapshot.usage = nil }
    }
    func saveConnection(_ provider: String, key: String, project: String = "") {
        guard !refreshing else { message = "请等待本次刷新结束"; return }
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { message = "请填写密钥"; return }
        guard !value.contains(where: { $0.isWhitespace }) else { message = "密钥不能包含空格或换行"; return }
        do {
            try Vault.save(value, account: provider)
            generation += 1; keys[provider] = value
            #if UNIFIED_DESK
            if let id = APIProvider(rawValue: provider) { access[id] = .ready }
            #endif
            if provider == "openai" {
                hasOpenAI = true; snapshot.costs = nil; snapshot.costHistory = nil; snapshot.usage = nil; snapshot.hourly = nil; snapshot.weekly = nil
                defaults.set(project.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "project")
                errors["costs"] = nil; errors["usage"] = nil; errors["history24"] = nil; errors["history7"] = nil
            } else { hasDeepSeek = true; snapshot.balances = nil; snapshot.available = nil }
            errors[provider] = nil; message = "连接已保存，正在读取 API 数据"; persist()
            requestRefresh()
        } catch { message = error.localizedDescription }
    }
    func remove(_ p: String) {
        guard !refreshing else { return }
        do {
            try Vault.delete(p); keys[p] = nil; generation += 1; errors[p] = nil
            #if UNIFIED_DESK
            if let id = APIProvider(rawValue: p) { setAccess(.missing, for: id) }
            #endif
            if p == "openai" { hasOpenAI = false; snapshot.costs = nil; snapshot.costHistory = nil; snapshot.usage = nil; snapshot.hourly = nil; snapshot.weekly = nil; errors["costs"] = nil; errors["usage"] = nil; errors["history24"] = nil; errors["history7"] = nil; defaults.removeObject(forKey: "project") }
            else { hasDeepSeek = false; snapshot.balances = nil; snapshot.available = nil }
            persist(); onChange?(); message = "连接和缓存已移除"
        } catch { message = error.localizedDescription }
    }
    func refresh(manual: Bool = false) async {
        guard !refreshing, !preview, !Task.isCancelled else { return }
        #if UNIFIED_DESK
        guard hostedActive else { return }
        if manual { checkStudioImport() }
        #else
        checkStudioImport()
        #endif
        if manual || lastGoogleAttempt == nil { refreshGoogle(force: manual) }
        SiliconWebLogin.shared.syncCurrentBill(force: manual)
        refreshing = true; defer { refreshing = false; onChange?() }
        expireMonth(); let month = creditSchedule.period(); let revision = generation
        if let key = keys["openai"] {
            let project = defaults.string(forKey: "project") ?? ""
            do {
                let c = try await client.costReport(key: key, month: month, project: project)
                if revision == generation { snapshot.costs = Record(value: c.totals, date: Date(), period: month.id); snapshot.costHistory = Record(value: c.points, date: Date(), period: month.id); errors["costs"] = nil }
            } catch {
                guard !Task.isCancelled, revision == generation else { return }
                errors["costs"] = safe(error)
            }
            do {
                guard !Task.isCancelled, generation == revision else { return }
                let u = try await client.usage(key: key, month: month, project: project)
                if revision == generation { snapshot.usage = Record(value: u, date: Date(), period: month.id); errors["usage"] = nil }
            } catch {
                guard !Task.isCancelled, revision == generation else { return }
                errors["usage"] = safe(error)
            }
            for hourly in [true, false] {
                let id = hourly ? "history24" : "history7"
                do {
                    guard !Task.isCancelled, generation == revision else { return }
                    let points = try await client.usageHistory(key: key, now: month.end, project: project, hourly: hourly)
                    if revision == generation {
                        let record = Record(value: points, date: Date(), period: Optional<String>.none)
                        if hourly { snapshot.hourly = record } else { snapshot.weekly = record }
                        errors[id] = nil
                    }
                } catch {
                    guard !Task.isCancelled, revision == generation else { return }
                    errors[id] = safe(error)
                }
            }
        }
        if let key = keys["deepseek"] {
            do {
                guard !Task.isCancelled, generation == revision else { return }
                let (balances, available) = try await client.balance(key: key)
                if revision == generation { snapshot.balances = Record(value: balances, date: Date(), period: nil); snapshot.available = available; errors["deepseek"] = nil }
            } catch {
                guard !Task.isCancelled, revision == generation else { return }
                errors["deepseek"] = safe(error)
            }
        }
        guard !Task.isCancelled, revision == generation else { return }
        expireMonth(); persist()
    }
    private func safe(_ error: Error) -> String {
        if let p = error as? APIProblem { return p.message }
        if let u = error as? URLError, u.code == .timedOut { return "网络超时，保留上次数据" }
        return "网络或数据读取失败，请稍后刷新"
    }
    private func persist() {
        guard !preview else { return }
        do {
            #if UNIFIED_DESK
            guard hostedActive else { return }
            let data = try stableEncoding(snapshot)
            guard data != lastCache, lastCache != nil || data != Data("{}".utf8) else { return }
            #else
            let data = try JSONEncoder().encode(snapshot)
            #endif
            let dir = cache.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: cache, options: .atomic)
            #if UNIFIED_DESK
            lastCache = data
            #endif
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: cache.path)
        } catch { message = "缓存保存失败，本次读取仍可显示" }
    }
    func saveCreditSchedule(_ value:CreditSchedule) {
        guard !refreshing else {message="请等待本次刷新结束";return}
        guard value.valid,Month.calendar.startOfDay(for:value.firstStart)<=Date() || !value.firstEnabled else {message="请检查日期和美元额度";return}
        guard let data=try? JSONEncoder().encode(value) else{return}
        defaults.set(data,forKey:"openaiCreditSchedule");generation+=1;creditSchedule=value
        expireMonth();persist();onChange?();message="统计周期已保存，正在重新读取"
        requestRefresh()
    }
    var periodLabel:String {creditSchedule.startDay==1 && !creditSchedule.firstEnabled ? "本月消耗":"本期消耗"}
    var periodRange:String {
        let p=creditSchedule.period();let f=DateFormatter();f.timeZone=TimeZone(secondsFromGMT:0);f.dateFormat="yyyy-MM-dd"
        return f.string(from:p.start)+" → "+f.string(from:p.nextStart)+" · UTC"
    }
    // Convert only at the presentation boundary. Amounts, limits and schedules stay native.
    var allowanceText: String? { creditSchedule.allowance().map { displayCurrency.text($0, "USD") } }
    func remainingUSD(at now: Date) -> Decimal? {
        guard (defaults.string(forKey: "project") ?? "").isEmpty,
              let costs = snapshot.costs, costs.period == creditSchedule.period(now: now).id,
              let spent = costs.value["USD"] else { return nil }
        return creditSchedule.estimatedRemaining(spent: spent, now: now)
    }
    func remainingText(at now: Date) -> String? {
        remainingUSD(at: now).map { displayCurrency.text($0, "USD") }
    }
    var estimateText: String? { remainingText(at: Date()) }

    private func formattedAmounts(_ rows: [(String, Decimal)], using fx: DisplayCurrency) -> String {
        guard !rows.isEmpty else { return "—" }
        let distinguish = rows.count > 1 && fx.code != "original"
        return rows.map { code, amount in
            (distinguish ? code + " " : "") + fx.text(amount, code)
        }.joined(separator: " / ")
    }
    func costs(using fx: DisplayCurrency) -> String {
        formattedAmounts(snapshot.costs?.value.sorted { $0.key < $1.key }.map { ($0.key, $0.value) } ?? [], using: fx)
    }
    func balances(using fx: DisplayCurrency) -> String {
        formattedAmounts(snapshot.balances?.value.map { ($0.currency, $0.total) } ?? [], using: fx)
    }
    var costText: String { costs(using: displayCurrency) }
    var balanceText: String { balances(using: displayCurrency) }
    func siliconText(_ record: Record<SiliconAmount>?) -> String {
        record.map { displayCurrency.text($0.value.amount, $0.value.currency) } ?? "—"
    }
    var siliconBalanceText: String { siliconText(displayedSilicon.siliconBalance) }
    var siliconCurrentBill: Record<SiliconAmount>? {
        guard displayedSilicon.siliconMonthly?.period == SiliconPageReading.currentMonth() else { return nil }
        return displayedSilicon.siliconMonthly
    }
}
