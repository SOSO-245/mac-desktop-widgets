// From projects/api-usage, compile with swiftc -parse-as-library
// Sources/{Core,SiliconReading,GoogleMonitoring,UsageWindow,UsageBars}.swift Tests/UsageBarsTests.swift
import SwiftUI

// No keychain, cache, or network access.
let muted = Color.secondary
final class Store: ObservableObject {
    struct Cache { var trend: Record<GoogleTrend>? }
    let snapshot = Snapshot()
    let gemini = Cache()
    let googleRefreshing = false
    let errors: [String: String] = [:]
}

@main struct UsageBarsTests {
    @MainActor static func main() throws {
        let now = try Date("2027-01-01T00:12:00Z", strategy: .iso8601)
        func point(_ days: Int, _ tokens: Int64) -> UsagePoint {
            UsagePoint(date: now.addingTimeInterval(Double(days * 86400)), tokens: tokens, requests: 0)
        }
        let weekly = [point(-7, 100), point(-6, 2), point(-2, 40), point(1, 999)]
        let hourly = UsageWindow(hourly: true, now: now, openAI: [point(0, 10)], gemini: [point(-2, 40)])
        precondition(hourly.geminiTotal == nil && hourly.openTotal == 10)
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
