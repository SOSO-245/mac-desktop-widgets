import Foundation

/// Only this structure goes into the keychain. No OAuth values in the numeric cache.
struct GoogleConnection: Codable {
    static let account = "google.monitoring.oauth.v1"
    let id: UUID
    let project: String
    let credential: GoogleCredential?
    var service: GoogleServiceAccount? = nil
    func accessToken() async throws -> String {
        if let service { return try await service.accessToken() }
        guard let credential else { throw APIProblem(message:"请重新连接 Google 监测账号") }
        return try await GoogleOAuth.accessToken(for:credential)
    }
}

struct GeminiCache: Codable {
    var balance: Record<GeminiBalance>?
    var grant: Record<GeminiBalance>?
    var lastStudioRead: Date?
    var prepaidReference: GeminiBalance?
    var ledger: GeminiLedger?
    var yenPerDollar: Decimal?
    var trend: Record<GoogleTrend>?
    var connectionID: UUID?
    var project: String?

    // Freeze the first verified prepaid amount, including on upgrade from 1.5.1.
    // Never infer a debit from the credit amount or from the token chart.
    mutating func captureReference() {
        guard prepaidReference == nil, let p = balance, p.period == "studio",
              let g = grant, g.period == "studio", g.date == p.date,
              g.value.currency == p.value.currency, p.value.amount > 0 else { return }
        prepaidReference = p.value
    }

    var prepaidDecrease: GeminiBalance? {
        guard let g = shownGrant, g.amount == 0, let p = shownPrepay,
              let ref = prepaidReference, ref.currency == p.currency, p.currency == g.currency,
              ref.amount > 0, p.amount < ref.amount else { return nil }
        // Capped at the full deposit if a delayed charge made the wallet negative.
        return GeminiBalance(amount: ref.amount - max(0, p.amount), currency: p.currency)
    }

    // The local import contains two verified amounts only. A refresh must never
    // infer an exhausted grant from an absent field or overwrite newer manual data.
    struct StudioReading: Codable {
        let recordedAt: TimeInterval
        let grantJPY: String
        let prepaidJPY: String
    }

    mutating func importStudio(_ data: Data, now: Date) -> Bool {
        guard data.count <= 1024,
              let row = try? JSONDecoder().decode(StudioReading.self, from: data),
              row.recordedAt > 0, row.recordedAt <= now.timeIntervalSince1970,
              let g = try? GeminiBalance.parseGrant(row.grantJPY, currency: "JPY"),
              let p = try? GeminiBalance.parse(row.prepaidJPY, currency: "JPY") else { return false }
        let date = Date(timeIntervalSince1970: row.recordedAt)
        guard date > (lastStudioRead ?? .distantPast),
              date > (grant?.date ?? .distantPast), date > (balance?.date ?? .distantPast) else { return false }
        captureReference()
        grant = Record(value: g, date: date, period: "studio")
        balance = Record(value: p, date: date, period: "studio")
        captureReference()
        lastStudioRead = date
        ledger = nil
        if let project { bindEstimate(project:project) }
        return true
    }

    mutating func select(_ connection: GoogleConnection?) {
        if connectionID != connection?.id || project != connection?.project { trend = nil }
        connectionID = connection?.id
        project = connection?.project
        if let project { bindEstimate(project:project) }
        // Both billing account readings are independent of project-level monitoring.
    }

    static func sample(now: Date = Date()) -> Self {
        func points(_ values: [Int64], step: TimeInterval) -> [UsagePoint] {
            values.enumerated().map { i, n in
                UsagePoint(date: now.addingTimeInterval(Double(i - values.count + 1) * step),
                           tokens: n * 1000, requests: 0)
            }
        }
        let hours = points([0,0,1,0,0,2,1,6,12,3,0,0,4,20,46,28,83,112,134,58,21,6,4,0], step: 3600)
        let days = points([610,440,910,750,1700,930,520], step: 86400)
        return Self(balance: Record(value: GeminiBalance(amount: 3200, currency: "JPY"), date: now, period: nil),
                    grant: Record(value: GeminiBalance(amount: 4840, currency: "JPY"), date: now, period: nil),
                    trend: Record(value: GoogleTrend(hourly: hours, weekly: days, note: nil), date: now, period: nil),
                    connectionID: UUID(), project: "sample-project")
    }
}

@MainActor extension Store {
    func checkStudioImport() {
        guard !preview else { return }
        if gemini.prepaidReference == nil {
            var old = gemini
            old.captureReference()
            if old.prepaidReference != nil { gemini = old; persistGemini() }
        }
        let file = geminiCacheURL.deletingLastPathComponent().appendingPathComponent("studio-balances.json")
        guard let attrs = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              attrs.isRegularFile == true, attrs.isSymbolicLink != true, (attrs.fileSize ?? 1025) <= 1024,
              let data = try? Data(contentsOf: file) else { return }
        var updated = gemini
        guard updated.importStudio(data, now: Date()) else { return }
        gemini = updated
        persistGemini()
        onChange?()
    }
    func geminiText(_ balance: GeminiBalance?, estimated: Bool = true) -> String {
        guard let balance else { return "—" }
        if displayCurrency.code == "original" {
            return estimated ? balance.shortEstimate : balance.displayText
        }
        return displayCurrency.text(balance.amount, balance.currency)
    }
    var geminiBalanceText: String {
        if gemini.localEstimate != nil { return geminiText(gemini.shownPrepay) }
        return geminiText(gemini.balance?.value, estimated: false)
    }

    var geminiTitle: String {
        if gemini.localEstimate != nil { return gemini.prepaidDecrease != nil ? "预付已用·估" : "赠金估算" }
        return gemini.grant == nil ? "预付余额" : "赠金"
    }
    var geminiPrimary: String {
        if let debit = gemini.prepaidDecrease {
            let text = geminiText(debit, estimated: gemini.localEstimate != nil)
            return text.hasPrefix("<") ? ">−" + text.dropFirst() : "−" + text
        }
        if gemini.localEstimate != nil { return geminiText(gemini.shownGrant) }
        return geminiText(gemini.grant?.value ?? gemini.balance?.value, estimated: false)
    }
    var geminiAlert: String? {
        guard let grant = gemini.shownGrant else { return nil }
        if gemini.prepaidDecrease != nil { return "已动用预付" }
        if grant.amount == 0 { return "赠金已用尽" }
        if let prepay = gemini.shownPrepay, prepay.amount <= 0 { return "预付已用尽" }
        if grant.currency == "JPY", grant.amount <= 1000 { return "赠金不足" }
        return nil
    }
    var geminiDetail: String {
        #if UNIFIED_DESK
        if let hint = googleAccessHint {
            return (gemini.balance == nil ? "" : "预付 " + geminiBalanceText + " · ") + hint
        }
        if googleRefreshing { return "正在同步 Google 用量" }
        if let googleBlock { return "Google " + googleBlock.rawValue + " · 查看设置" }
        if errors["googleUsage"] != nil || errors["googleAuth"] != nil { return "Google 同步失败 · 查看设置" }
        #endif
        guard gemini.grant != nil else { return gemini.balance == nil ? "点击导入余额" : geminiStamp }
        let prepay = "预付 " + geminiBalanceText
        if let l = gemini.activeLedger {
            let status: String
            if errors["googleAuth"] != nil || errors["googleUsage"] != nil { status = "同步失败" }
            else if l.warning != nil { status = "部分估算" }
            else if let alert = geminiAlert { status = alert }
            else if let check = l.checked {
                let time = check.formatted(.dateTime.hour(.twoDigits(amPM:.omitted)).minute(.twoDigits))
                status = Date().timeIntervalSince(check) > 900 ? "待更新" : (l.charges.isEmpty ? "暂无用量 " : "估算 ") + time
            } else { status = "待同步" }
            return prepay + " · " + status
        }
        if gemini.project != nil && gemini.activeLedger == nil { return prepay + " · 请校准" }
        return prepay + " · " + (geminiAlert ?? geminiStamp)
    }
    var geminiStamp: String {
        guard let reading = gemini.grant ?? gemini.balance else { return "点击导入余额" }
        let date = reading.date
        let format = DateFormatter()
        format.dateFormat = Calendar.current.isDateInToday(date) ? "HH:mm" : "MM/dd HH:mm"
        if reading.period == "studio" && Date().timeIntervalSince(date) > 35 * 60 {
            return "待核对 " + format.string(from: date)
        }
        return (reading.period == "studio" ? "官网 " : "手动 ") + format.string(from: date)
    }

    func setGeminiGrant(_ value: GeminiBalance?) {
        gemini.lastStudioRead = Date()
        gemini.ledger = nil
        gemini.grant = value.map { Record(value: $0, date: Date(), period: nil) }
        persistGemini()
        onChange?()
    }

    func setGeminiBalance(_ value: GeminiBalance?) {
        if gemini.prepaidReference?.currency != value?.currency { gemini.prepaidReference = nil }
        gemini.lastStudioRead = Date()
        gemini.ledger = nil
        gemini.balance = value.map { Record(value: $0, date: Date(), period: nil) }
        persistGemini()
        onChange?()
    }

    func resetPrepaidReference() {
        guard let p = gemini.balance?.value, p.amount > 0 else { return }
        gemini.prepaidReference = p
        persistGemini()
        onChange?()
    }

    func calibrateGoogle(grant: GeminiBalance, prepaid: GeminiBalance, reset: Bool) {
        guard !preview, grant.currency == prepaid.currency, grant.amount >= 0, prepaid.amount >= 0 else { return }
        gemini.calibrate(grant,prepaid,at:Date(),newReference:reset)
        persistGemini()
        onChange?()
        refreshGoogle(force:true)
    }

    func setYenRate(_ rate: Decimal) {
        guard !preview, rate > 0, rate <= 10000 else { return }
        gemini.yenPerDollar = rate
        persistGemini()
        onChange?()
    }

    private func persistGemini() {
        guard !preview else { return }
        do {
            try FileManager.default.createDirectory(at: geminiCacheURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(gemini).write(to: geminiCacheURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: geminiCacheURL.path)
            errors["googleCache"] = nil
        } catch {
            errors["googleCache"] = "Gemini 缓存写入失败，重启后请重新核对数据"
        }
    }

    func loadGoogleConnection() {
        guard !preview, defaults.bool(forKey: "googleMonitoringEnabled") else {
            if !preview { gemini.select(nil) }
            return
        }
        do {
            guard let encoded = try Vault.read(GoogleConnection.account),
                  let connection = try? JSONDecoder().decode(GoogleConnection.self, from: Data(encoded.utf8)),
                  GoogleMonitoring.validProject(connection.project) else {
                throw APIProblem(message: "无法恢复 Google 授权，请重新连接")
            }
            googleConnection = connection
            gemini.select(connection)
            errors["googleAuth"] = nil
        } catch {
            errors["googleAuth"] = (error as? APIProblem)?.message ?? "无法读取 Google 授权，请重新连接"
        }
    }

    var googleStatus: String {
        if googleRefreshing { return "同步中" }
        if let googleBlock { return googleBlock.rawValue }
        if errors["googleUsage"] != nil { return "同步失败" }
        return googleVerified ? "已连接" : "待验证"
    }

    func connectGoogle(project: String, clientJSON: Data? = nil) {
        guard GoogleMonitoring.validProject(project) else { return }
        let existing = googleConnection
        authorizeGoogle {
            let client: GoogleOAuth.Client
            if let clientJSON {
                client = try GoogleOAuth.Client.load(clientJSON)
            } else {
                guard let existing, existing.project == project, existing.service == nil,
                      let saved = existing.credential else {
                    throw APIProblem(message: "请先选择当前项目的桌面客户端 JSON")
                }
                client = GoogleOAuth.Client(client_id: saved.clientID, client_secret: saved.clientSecret)
            }
            let credential = try await GoogleOAuth.authorize(client: client)
            return GoogleConnection(id: UUID(), project: project, credential: credential)
        }
    }

    func connectService(data: Data, project: String = "") {
        authorizeGoogle {
            let account = try GoogleServiceAccount.load(data)
            let target = project.isEmpty ? account.projectID : project
            guard GoogleMonitoring.validProject(target) else { throw APIProblem(message: "项目 ID 无效") }
            return GoogleConnection(id: UUID(), project: target, credential: nil, service: account)
        }
    }

    // Keep the active connection and its trend until the replacement can actually read usage.
    private func authorizeGoogle(_ candidate: @escaping @MainActor () async throws -> GoogleConnection) {
        guard !preview, !googleAuthorizing else { return }
        googleAuthorizing = true
        errors["googleAuth"] = nil
        googleAuthorizationTask = Task {
            defer { googleAuthorizing = false; googleAuthorizationTask = nil }
            do {
                try Task.checkCancellation()
                let connection = try await candidate()
                try Task.checkCancellation()
                let token = try await connection.accessToken()
                let now = Date()
                let since = connection.project == gemini.project ? gemini.activeLedger?.queryStart : nil
                let trend = try await GoogleMonitoring().usage(project: connection.project, accessToken: token,
                                                               now: now, since: since ?? gemini.grant?.date)
                try Task.checkCancellation()
                let encoded = String(decoding: try JSONEncoder().encode(connection), as: UTF8.self)
                try Vault.save(encoded, account: GoogleConnection.account)
                guard try Vault.read(GoogleConnection.account) == encoded else {
                    throw APIProblem(message: "未能核验本机钥匙串，连接未完成")
                }
                cancelGoogleRefresh()
                defaults.set(true, forKey: "googleMonitoringEnabled")
                googleConnection = connection
                gemini.select(connection)
                gemini.applyTrend(trend, at: now)
                googleVerified = true
                lastGoogleAttempt = now
                persistGemini()
                onChange?()
            } catch {
                if !Task.isCancelled {
                    errors["googleAuth"] = (error as? APIProblem)?.message ?? "Google 授权未完成，请重试"
                }
            }
        }
    }

    private func cancelGoogleRefresh() {
        googleUsageTask?.cancel()
        googleUsageTask = nil
        googleRefreshing = false
        lastGoogleAttempt = nil
        errors["googleUsage"] = nil
    }

    func disconnectGoogle() {
        guard !preview, !googleAuthorizing else { return }
        do {
            try Vault.delete(GoogleConnection.account)
            cancelGoogleRefresh()
            googleConnection = nil
            defaults.removeObject(forKey: "googleMonitoringEnabled")
            #if UNIFIED_DESK
            defaults.removeObject(forKey: APIProvider.google.resumeKey)
            #endif
            gemini.select(nil)
            errors["googleAuth"] = nil
            persistGemini()
            onChange?()
        } catch {
            errors["googleAuth"] = "钥匙串未能移除 Google 授权，请重试"
        }
    }

    func refreshGoogle(force: Bool, retryBlocked: Bool = false) {
        guard !preview, !googleRefreshing, !googleAuthorizing, let connection = googleConnection,
              googleBlock == nil || retryBlocked else { return }
        // Each sync reads several monitoring metrics for the two rolling windows.
        if !force, let lastGoogleAttempt, Date().timeIntervalSince(lastGoogleAttempt) < 295 { return }
        lastGoogleAttempt = Date()
        googleRefreshing = true
        googleUsageTask = Task {
            defer {
                if googleConnection?.id == connection.id {
                    googleRefreshing = false
                    googleUsageTask = nil
                    onChange?()
                }
            }
            do {
                let token = try await connection.accessToken()
                try Task.checkCancellation()
                let now = Date()
                let value = try await GoogleMonitoring().usage(project: connection.project, accessToken: token, now: now, since:gemini.activeLedger?.queryStart)
                guard !Task.isCancelled, googleConnection?.id == connection.id else { return }
                gemini.applyTrend(value,at:now)
                googleVerified = true
                googleBlock = nil
                errors["googleUsage"] = nil
                errors["googleAuth"] = nil
                persistGemini()
            } catch {
                guard !Task.isCancelled, googleConnection?.id == connection.id else { return }
                let problem = error as? APIProblem
                googleVerified = false
                googleBlock = problem?.googleBlock
                errors["googleUsage"] = problem?.message ?? "Google 监控读取失败，请稍后重试"
                #if UNIFIED_DESK
                if CommandLine.arguments.contains("--report-ready") {
                    print("google-sync", googleBlock?.rawValue ?? "retryable")
                    fflush(stdout)
                }
                #endif
            }
        }
    }
}
