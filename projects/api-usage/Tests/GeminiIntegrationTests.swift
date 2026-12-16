import Foundation

@main struct GeminiIntegrationTests {
    @MainActor static func main() throws {
        var count = 0
        func check(_ ok: Bool, _ label: String) { precondition(ok, label); count += 1 }
        let now = try Date("2027-01-01T00:12:00Z", strategy: .iso8601)
        func point(_ seconds: Int, _ tokens: Int64) -> UsagePoint {
            UsagePoint(date: now.addingTimeInterval(Double(seconds)), tokens: tokens, requests: 0)
        }
        let w = UsageWindow(hourly: true, now: now,
                            openAI: [point(-86400, 999), point(-82800, 0), point(-1, 20), point(1, 55)],
                            gemini: [point(-3600, 27), point(-720, 10), point(0, 9)])
        check(w.slots.count == 24, "24 fixed slots")
        check(w.slots.first?.id.ISO8601Format() == "2026-12-31T01:00:00Z", "UTC year rollover")
        check(w.slots.last?.id.ISO8601Format() == "2027-01-01T00:00:00Z", "current hour")
        check(w.slots.first?.openAI == 0 && w.slots.first?.gemini == nil, "explicit zero and missing")
        check(w.slots[22].gemini == 27 && w.slots[22].openAI == nil, "sparse series aligned")
        check(w.slots[23].openAI == 20 && w.slots[23].gemini == 9, "last sample wins within slot")
        check(w.peak == 27, "shared scale")
        check(w.openTotal == 20 && w.geminiTotal == 36, "separate totals, out-of-range ignored")
        let d = UsageWindow(hourly: false, now: now, openAI: [],
                            gemini: [point(-86400 * 7, 5), point(-86400 * 6, 15), point(-721, 3), point(0, 0)])
        check(d.slots.count == 7 && d.slots[0].gemini == 15, "7 UTC days")
        check(d.openTotal == nil && d.geminiTotal == 18, "Google only")
        check(d.slots[5].gemini == 3 && d.slots[6].gemini == 0, "day rollover")
        let e = UsageWindow(hourly: true, now: now, openAI: [point(0, 0)], gemini: [])
        check(e.openTotal == 0 && e.geminiTotal == nil && e.peak == 1, "zero-safe scale")
        let x = UsageWindow(hourly: true, now: now, openAI: [point(0, .max), point(-3600, 1)], gemini: [])
        check(x.openTotal == nil, "overflow guard")

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let name = "APIUsageIsolatedGeminiTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder); defaults.removePersistentDomain(forName: name) }
        let cache = folder.appendingPathComponent("cache.json")
        let old = Data(#"{"available":true,"balances":{"value":[{"currency":"CNY","total":29.45,"granted":0,"topped":29.45}],"date":12345}}"#.utf8)
        try old.write(to: cache)
        let store = Store(dataFolder: folder, defaults: defaults)
        check(store.snapshot.balances?.value.first?.total == 29.45, "legacy cache decoded")
        check(store.gemini.balance == nil && store.gemini.trend == nil && store.geminiBalanceText == "—", "new install unknowns")
        var changes = 0
        store.onChange = { changes += 1 }
        let value = try GeminiBalance.parse("Prepay balance US$0.00", currency: "USD")
        store.setGeminiBalance(value)
        check(changes == 1 && store.gemini.balance?.value == value, "notify on manual reading")
        let restored = Store(dataFolder: folder, defaults: defaults)
        check(restored.gemini.balance?.date == store.gemini.balance?.date, "import time retained")
        check(restored.gemini.balance?.value.amount == 0 && restored.geminiBalanceText.hasPrefix("$"), "real zero round trip")
        check(restored.gemini.trend == nil, "balance cannot produce tokens")
        let attrs = try FileManager.default.attributesOfItem(atPath: store.geminiCacheURL.path)
        check((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600, "private cache")
        let simulated = GoogleCredential(clientID: "never-in-numeric-cache", clientSecret: "secret-placeholder",
                                         refreshToken: "refresh-placeholder")
        let connection = GoogleConnection(id: UUID(), project: "sample-project", credential: simulated)
        store.gemini.select(connection)
        store.gemini.trend = GeminiCache.sample(now: now).trend
        store.gemini.select(connection)
        check(store.gemini.trend?.value.weekly.count == 7, "unchanged connection keeps cache")
        store.setGeminiBalance(nil)
        check(store.gemini.trend != nil && store.gemini.balance == nil, "remove manual balance only")
        let serialized = try String(contentsOf: store.geminiCacheURL, encoding: .utf8)
        check(!serialized.contains("never-in-numeric-cache") && !serialized.contains("placeholder") &&
              !serialized.contains("refreshToken") && !serialized.contains("clientSecret"), "cache has no credentials")
        let again = Store(dataFolder: folder, defaults: defaults)
        check(again.gemini.trend?.value.hourly.count == 24 && again.gemini.balance == nil, "trend persisted alone")
        again.setGeminiBalance(value)
        again.gemini.select(GoogleConnection(id: UUID(), project: connection.project, credential: simulated))
        check(again.gemini.trend == nil && again.gemini.balance != nil, "new authorization isolates trend only")
        again.gemini.trend = GeminiCache.sample().trend
        again.gemini.select(nil)
        check(again.gemini.trend == nil && again.gemini.project == nil && again.gemini.balance != nil, "disconnect isolation")
        let oldAfter = try Data(contentsOf: cache)
        check(oldAfter == old, "untouched original cache")
        try Data("invalid".utf8).write(to: store.geminiCacheURL)
        let damaged = Store(dataFolder: folder, defaults: defaults)
        check(damaged.gemini.balance == nil && damaged.snapshot.balances != nil, "malformed Gemini file cannot wipe legacy data")
        let incoming = folder.appendingPathComponent("studio-balances.json")
        func stage(_ gift: String, _ paid: String, _ seconds: Double) throws {
            try JSONEncoder().encode(GeminiCache.StudioReading(recordedAt: now.timeIntervalSince1970 + seconds,
                                                                grantJPY: gift, prepaidJPY: paid)).write(to: incoming)
        }
        var amounts = GeminiCache()
        func importAmounts(_ gift: String, _ paid: String, _ seconds: Double) throws -> Bool {
            try stage(gift, paid, seconds)
            return amounts.importStudio(try Data(contentsOf: incoming), now: now)
        }
        check(try importAmounts("4840", "3200", -40), "verified pair")
        check(amounts.grant?.value.displayText == "JP¥4,840" && amounts.balance?.value.displayText == "JP¥3,200", "separate readings")
        check(try !importAmounts("0", "3200", -100), "older import rejected")
        check(try !importAmounts("", "3200", -20), "missing grant is not zero")
        check(try !importAmounts("0", "bad", -15), "malformed pair")
        check(try !importAmounts("0", "3200", 180), "future timestamp")
        check(amounts.grant?.value.amount == 4840, "bad input preserves prior value")
        damaged.gemini = amounts
        check(damaged.geminiPrimary == "JP¥4,840" && damaged.geminiDetail.contains("JP¥3,200"), "grant first, separate prepay")
        check(damaged.geminiAlert == nil && damaged.geminiStamp.contains("官网"), "healthy and labeled")
        damaged.setGeminiGrant(GeminiBalance(amount: 1000, currency: "JPY"))
        check(damaged.geminiAlert == "赠金不足", "alert at threshold")
        damaged.setGeminiGrant(GeminiBalance(amount: 0, currency: "JPY"))
        check(damaged.geminiAlert == "赠金已用尽" && damaged.geminiPrimary == "JP¥0", "zero remains visible")
        let reread = Store(dataFolder: folder, defaults: defaults)
        check(reread.gemini.grant?.value.amount == 0 && reread.gemini.balance?.value.amount == 3200, "two amounts after restart")
        reread.setGeminiGrant(nil)
        check(reread.gemini.balance?.value.amount == 3200 && reread.geminiTitle == "预付余额", "separate clear")
        reread.setGeminiGrant(GeminiBalance(amount: 1, currency: "USD"))
        check(reread.geminiAlert == nil, "JPY threshold does not apply to USD")
        reread.setGeminiBalance(GeminiBalance(amount: 0, currency: "JPY"))
        check(reread.geminiAlert == "预付已用尽", "prepay exhausted warning")
        let fresh = Store(dataFolder: folder.appendingPathComponent("other"), defaults: defaults)
        try FileManager.default.createDirectory(at: fresh.geminiCacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let source = fresh.geminiCacheURL.deletingLastPathComponent().appendingPathComponent("studio-balances.json")
        let payload = GeminiCache.StudioReading(recordedAt: Date().timeIntervalSince1970 - 20, grantJPY: "2100", prepaidJPY: "900")
        try JSONEncoder().encode(payload).write(to: source)
        fresh.checkStudioImport()
        check(fresh.gemini.grant?.value.amount == 2100 && fresh.gemini.balance?.value.amount == 900, "file import")
        fresh.setGeminiGrant(nil)
        fresh.checkStudioImport()
        check(fresh.gemini.grant == nil, "no replay after clear")
        let ledger = Store(preview: true)
        ledger.gemini = amounts
        ledger.gemini.prepaidReference = nil
        ledger.gemini.captureReference()
        check(ledger.gemini.prepaidReference?.amount == 3200, "migrate verified 1.5.1 baseline")
        ledger.gemini.grant?.value = GeminiBalance(amount: 0, currency: "JPY")
        check(ledger.geminiPrimary == "JP¥0", "no debit yet")
        ledger.gemini.balance?.value = GeminiBalance(amount: 3000, currency: "JPY")
        check(ledger.geminiPrimary == "−JP¥200" && ledger.geminiDetail.contains("JP¥3,000"), "negative vs current balance")
        check(ledger.geminiAlert == "已动用预付", "debit warning")
        ledger.gemini.captureReference()
        check(ledger.gemini.prepaidReference?.amount == 3200, "fixed baseline across refreshes")
        ledger.gemini.grant?.value = GeminiBalance(amount: 1, currency: "JPY")
        check(ledger.geminiPrimary == "JP¥1", "grant takes priority")
        ledger.gemini.grant?.value = GeminiBalance(amount: 0, currency: "JPY")
        ledger.gemini.balance?.value = GeminiBalance(amount: 3300, currency: "JPY")
        check(ledger.geminiPrimary == "JP¥0", "top-up not treated as gift")
        ledger.gemini.balance?.value = GeminiBalance(amount: -25, currency: "JPY")
        check(ledger.geminiPrimary == "−JP¥3,200", "debit cannot exceed starting principal")
        ledger.gemini.balance?.value = GeminiBalance(amount: 50, currency: "USD")
        check(ledger.gemini.prepaidDecrease == nil, "never subtract different currencies")
        ledger.gemini.balance?.value = GeminiBalance(amount: 2950, currency: "JPY")
        ledger.resetPrepaidReference()
        check(ledger.geminiPrimary == "JP¥0", "manual reference renewal")
        let roundtrip = try JSONDecoder().decode(GeminiCache.self, from: JSONEncoder().encode(ledger.gemini))
        check(roundtrip.prepaidReference?.amount == 2950, "reference persisted")
        print("PASS \(count) Gemini 卡片趋势、缓存和旧版兼容检查")
    }
}
