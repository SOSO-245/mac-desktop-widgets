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
        // Repeated windows must replace prior estimates, never decrement the verified pair.
        let jpy = { (amount:Decimal) in GeminiBalance(amount:amount,currency:"JPY") }
        let usd = { (amount:Decimal) in GeminiBalance(amount:amount,currency:"USD") }
        let anchor = now.addingTimeInterval(-300)
        func sample(_ n:Int64, _ kind:String = "paid", _ mode:String = "", _ model:String = "gemini-4-carbon", _ offset:Double = -60) -> GoogleMeterPoint {
            GoogleMeterPoint(end:now.addingTimeInterval(offset),model:model,kind:kind,tokens:n,modality:mode)
        }
        func measured(_ points:[GoogleMeterPoint], start:Date?=nil) -> GoogleTrend {
            GoogleTrend(hourly:[], weekly:[],note:nil,metering:points,meteringStart:start ?? now.addingTimeInterval(-86400))
        }
        let review=Store(preview:true)
        review.gemini = GeminiCache()
        review.gemini.project="test-project"
        review.gemini.yenPerDollar=100
        review.gemini.calibrate(jpy(1000),jpy(3600),at:anchor,newReference:true)
        func apply(_ s:[GoogleMeterPoint]) { review.gemini.applyTrend(measured(s),at:now) }
        apply([])
        check(review.gemini.localEstimate == nil && review.geminiPrimary == "JP¥1,000","empty response leaves confirmed values")
        let m:Int64=1_000_000
        let paid=[sample(m),sample(100_000,"output","TEXT")]
        apply(paid)
        check(review.gemini.localEstimate == 600 && review.geminiPrimary == "JP¥400","separate input and output rates")
        apply(paid)
        check(review.gemini.localEstimate == 600,"idempotent query")
        apply([sample(m)])
        check(review.gemini.localEstimate == 600 && review.gemini.activeLedger?.warning != nil,"missing output preserves previous estimate")
        apply([sample(m),sample(400_000,"output","text")])
        check(review.geminiPrimary == "−JP¥200" && review.geminiBalanceText == "JP¥3,400","late output consumes only excess")
        check(review.geminiAlert == "已动用预付" && review.gemini.grant?.value == jpy(1000) && review.gemini.balance?.value == jpy(3600),"confirmed amounts immutable")
        apply([])
        check(review.geminiPrimary == "−JP¥200" && review.gemini.activeLedger?.warning != nil,"empty response cannot erase charges")
        apply([sample(m),sample(300_000,"output","text")])
        check(review.geminiPrimary == "JP¥0" && review.geminiAlert == "赠金已用尽","correct downward to exact depletion")
        apply([sample(m),sample(8*m,"output","text")])
        check(review.geminiPrimary == "−JP¥3,600" && review.geminiBalanceText == "JP¥0","cap at prepaid principal")
        apply([sample(m,"free"),sample(m,"output","TEXT")])
        check(review.gemini.localEstimate == 0,"free-only output ignored")
        apply([sample(m,"free"),sample(m,"paid"),sample(m,"output","text")])
        check(review.gemini.localEstimate == 400 && review.gemini.activeLedger?.warning != nil,"mixed tiers flagged")
        apply(paid)
        let restoredEstimate = try JSONDecoder().decode(GeminiCache.self,from:JSONEncoder().encode(review.gemini))
        check(restoredEstimate.shownGrant == jpy(400) && restoredEstimate.trend?.value.metering == nil,"restart retains journal not raw token histories")
        review.gemini.yenPerDollar = 150
        check(review.gemini.shownGrant == jpy(100),"manual exchange rate")
        review.gemini.project="other-project"
        check(review.gemini.localEstimate == nil,"do not use prior project")
        review.gemini.calibrate(jpy(0),jpy(3400),at:now.addingTimeInterval(-45),newReference:false)
        apply(paid)
        check(review.geminiPrimary == "−JP¥200" && review.gemini.localEstimate == nil,"manual anchor prevents replay and keeps debit history")
        review.gemini.calibrate(jpy(0),jpy(3400),at:anchor,newReference:true)
        apply(paid)
        check(review.geminiPrimary == "−JP¥900","fresh prepaid reference")
        review.gemini.calibrate(usd(20),usd(40),at:anchor,newReference:true)
        apply([sample(m,"paid","","gemini-4-carbon",-300),sample(m,"paid","","unknown-model")])
        check(review.gemini.localEstimate == 0 && review.gemini.activeLedger?.warning?.contains("unknown-model") == true,"exclusive boundary and missing price")
        apply([sample(m,"paid","","gemini-3.1-flash-image"),sample(m,"output","IMAGE","gemini-3.1-flash-image")])
        check(review.gemini.localEstimate == 60.5 && review.gemini.shownPrepay == usd(0),"image price and no FX for USD")
        review.gemini.calibrate(jpy(500),jpy(0),at:anchor,newReference:true)
        apply(paid)
        check(review.gemini.localEstimate == nil && review.geminiAlert == "预付已用尽","inactive wallet")
        check(GeminiPrice.rate("gemini-3.8-flash", at:now)?.input == 1.5 && GeminiPrice.rate("gemini-3.8-flash", at:now.addingTimeInterval(-3600))?.input == 0.75,"promotion boundary")
        review.gemini.calibrate(usd(8),usd(40),at:now.addingTimeInterval(-32*86400),newReference:true)
        apply(paid)
        check(review.gemini.activeLedger?.gap == true,"offline gap exposed")
        let timestamp = now.addingTimeInterval(60)
        let authoritative = GeminiCache.StudioReading(recordedAt:timestamp.timeIntervalSince1970,grantJPY:"50",prepaidJPY:"4200")
        check(try review.gemini.importStudio(JSONEncoder().encode(authoritative),now:timestamp),"fresh official correction accepted")
        check(review.gemini.localEstimate == nil && review.gemini.shownGrant == jpy(50),"official pair resets ledger")
        review.gemini.calibrate(jpy(2000),jpy(1000),at:anchor,newReference:true)
        review.gemini.yenPerDollar = 160
        let banana = "gemini-nano-banana-3"
        let generated = [sample(25,"paid","",banana), sample(2,"paid","",banana),
                         sample(1600,"output","image",banana), sample(300,"output","text",banana)]
        apply(generated)
        check(review.gemini.localEstimate == Decimal(string:"8.04648") && review.gemini.shownPrepay == jpy(1000),"Nano Banana 3 separate image and text pricing")
        apply(generated)
        check(review.geminiPrimary == "JP¥1,991.95" && review.gemini.activeLedger?.charges.count == 1, "replayed image sample remains one charge")
        review.displayCurrency = DisplayCurrency(code: "CNY", cny: 7, jpy: 153)
        check(review.geminiPrimary == "¥91.14", "converting the rounded JPY string would incorrectly give ¥91.13")
        check(review.gemini.yenPerDollar == 160 && review.gemini.localEstimate == Decimal(string: "8.04648"),
              "display rates never change the calibration ledger")

        let card = Store(preview: true, dataFolder: folder, defaults: defaults)
        card.gemini = GeminiCache()
        card.gemini.calibrate(jpy(0), jpy(3200), at: now, newReference: true)
        card.gemini.balance?.value = jpy(3000)
        card.displayCurrency = DisplayCurrency(code: "CNY")
        check(card.geminiPrimary == "−¥8.75" && card.geminiBalanceText == "¥131.25",
              "single minus for prepaid draw, separate balance")
        check(card.geminiAlert == "已动用预付" && card.gemini.prepaidReference == jpy(3200),
              "conversion preserves the prepaid reference")
        card.gemini.balance?.value = jpy(Decimal(string: "3199.99")!)
        check(card.geminiPrimary == ">−¥0.01", "sub-cent draw preserves sign and inequality")
        card.gemini.grant?.value = jpy(Decimal(string: "0.01")!)
        check(card.geminiPrimary == "<¥0.01", "sub-cent grant stays positive")
        card.gemini.grant?.value = jpy(1000)
        check(card.geminiPrimary == "¥43.75" && card.geminiAlert == "赠金不足", "native JPY threshold")
        card.gemini.grant?.value = jpy(1001)
        check(card.geminiPrimary == "¥43.79" && card.geminiAlert == nil, "threshold never compares CNY")
        card.snapshot.balances = Record(value: [
            Balance(currency: "CNY", total: 7, granted: 0, topped: 7),
            Balance(currency: "USD", total: 1, granted: 0, topped: 1)
        ], date: now)
        check(card.balanceText == "CNY ¥7.00 / USD ¥7.00", "keep each balance's original currency label")
        check(card.costText == "¥87.36" && card.allowanceText == "¥700.00" && card.estimateText == "¥612.64",
              "OpenAI cost, allowance and remainder use one display rate")
        check(card.creditSchedule.regularUSD == "100" && card.snapshot.costs?.value["USD"] == Decimal(string: "12.48"),
              "OpenAI source amounts unchanged")
        card.displayCurrency = DisplayCurrency(code: "USD")
        check(card.siliconBalanceText == "$13.60" && card.siliconText(card.siliconCurrentBill) == "$0.61",
              "Silicon balance and bill convert separately")
        card.displayCurrency = DisplayCurrency()
        check(card.geminiPrimary == "JP¥1,001" && card.costText == "$12.48" &&
              card.balanceText == "¥7.00 / $1.00" && card.siliconBalanceText == "¥95.20", "restore native display")
        card.displayCurrency = DisplayCurrency(code: "CNY")
        defaults.register(defaults: ["project": "fixture-only"])
        check(card.estimateText == nil && card.costText == "¥87.36", "no account remainder with project filter")
        print("PASS \(count) Gemini 卡片趋势、缓存和旧版兼容检查")
    }
}
