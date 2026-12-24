import SwiftUI

// No keychain, cache, or network access.
let muted = Color.secondary

@main struct UsageBarsTests {
    @MainActor static func main() throws {
        let now = try Date("2027-01-01T00:12:00Z", strategy: .iso8601)
        func point(_ days: Int, _ tokens: Int64) -> UsagePoint {
            UsagePoint(date: now.addingTimeInterval(Double(days * 86400)), tokens: tokens, requests: 0)
        }
        let weekly = [point(-7, 100), point(-6, 2), point(-2, 40), point(1, 999)]
        let hourly = UsageWindow(hourly: true, now: now, openAI: [point(0, 10)], gemini: [point(-2, 40)])
        precondition(hourly.geminiTotal == nil && hourly.openTotal == 10)
        let slot = hourly.slots.last!, fx = DisplayCurrency()
        var snapshot = Snapshot()
        func cost(_ hours: Bool) -> String {
            UsageBarCost.openAI(slot, hourly: hours, snapshot: snapshot, fx: fx).amount
        }
        precondition(cost(false) == "—")
        let day = Month.calendar.startOfDay(for: now)
        snapshot.costHistory = Record(value: [CostPoint(day: day, currency: "USD", amount: 8)], date: now)
        precondition(cost(false) == fx.text(8, "USD") && cost(true) == "—")
        snapshot.hourly = Record(value: [point(0, 10)], date: now)
        snapshot.weekly = Record(value: [UsagePoint(date: day, tokens: 40, requests: 1)], date: now)
        precondition(cost(true) == fx.text(2, "USD"))
        snapshot.weekly?.date = now.addingTimeInterval(-60)
        precondition(cost(true) == "—")
        precondition(UsageBarCost.gemini(slot, hourly: true, cache: GeminiCache(), fx: fx).amount == "—")
        func hint(_ current: Int64?, selectedHours: Bool = true, blocked: Bool = false) -> String? {
            UsageBars.googleWeekHint(hourly: selectedHours, current: current, weekly: weekly, now: now, blocked: blocked)
        }
        precondition(hint(hourly.geminiTotal) == "7天 42")
        precondition(hint(0) == nil && hint(12) == nil)
        precondition(hint(nil, selectedHours: false) == nil && hint(nil, blocked: true) == nil)
        precondition(UsageBars.googleWeekHint(hourly: true, current: nil, weekly: [point(-7, 2)], now: now, blocked: false) == nil)
        precondition(UsageBars.googleWeekHint(hourly: true, current: nil, weekly: [], now: now, blocked: false) == nil)
        print("PASS 24 小时缺测时提示 7 天合计，保留零值、同步状态与原时间窗口")
    }
}
