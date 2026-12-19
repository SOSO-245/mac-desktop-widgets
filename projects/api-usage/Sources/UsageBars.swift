import SwiftUI

let openBar = Color(red: 0.59, green: 0.46, blue: 1)
let geminiBar = Color(red: 1, green: 0.70, blue: 0.34)

struct UsageBars: View {
    @ObservedObject var store: Store
    var height: CGFloat = 40
    var narrow = false
    @AppStorage("chartRange") private var range = "24h"

    // When the primary number is a Gemini Token window, keep its graph in the same window.
    private var tokenRange: Bool? {
        #if UNIFIED_DESK
        if narrow && store.smallMetric == .gemini24h { return true }
        if narrow && store.smallMetric == .gemini7d { return false }
        #endif
        return nil
    }
    private var hourly: Bool { tokenRange ?? (range == "24h") }
    private func setHourly(_ value: Bool) {
        #if UNIFIED_DESK
        if tokenRange != nil {
            store.setSmallMetric(value ? .gemini24h : .gemini7d)
            return
        }
        #endif
        range = value ? "24h" : "7d"
    }
    private var record: Record<[UsagePoint]>? { hourly ? store.snapshot.hourly : store.snapshot.weekly }
    private var openError: Bool { store.errors[hourly ? "history24" : "history7"] != nil || store.errors["openai"] != nil }
    private var googleError: Bool {
        #if UNIFIED_DESK
        if store.googleAccessHint != nil { return true }
        #endif
        return store.errors["googleUsage"] != nil || store.errors["googleAuth"] != nil
    }

    private var googleEmptyText: String {
        #if UNIFIED_DESK
        if let hint = store.googleAccessHint { return hint }
        if store.googleRefreshing { return "同步中" }
        if googleError { return "同步失败" }
        if let trend = store.gemini.trend, store.googleConnection != nil {
            return Date().timeIntervalSince(trend.date) > 900 ? "待同步" : "暂无数据"
        }
        #endif
        return "—"
    }

    // Keep the selected hourly chart intact. Only offer a separately labelled
    // weekly total when no hourly sample (including a reported zero) exists.
    static func googleWeekHint(hourly: Bool, current: Int64?, weekly: [UsagePoint], now: Date, blocked: Bool) -> String? {
        guard hourly, current == nil, !blocked, !weekly.isEmpty,
              let total = UsageWindow(hourly: false, now: now, openAI: [], gemini: weekly).geminiTotal else { return nil }
        return "7天 " + compact(total)
    }

    private func legend(_ name: String, _ color: Color, total: Int64?, warning: Bool, date: Date?,
                        empty: String = "—", weekHint: String? = nil) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(name)
            if let weekHint {
                Button(narrow ? "7天↗" : weekHint) { setHourly(false) }
                    .buttonStyle(.plain).foregroundStyle(.cyan)
                    .accessibilityLabel("Gemini " + weekHint + " Token，查看 7 天")
                    .help("24 小时内没有 Gemini 读数，点击查看 7 天统计")
            } else if !narrow {
                Text(total.map(compact) ?? empty).monospacedDigit().foregroundStyle(.white)
            }
            if warning { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
        }
        .help(name + " · " + (date.map { "最后更新 " + $0.formatted() } ?? "暂无统计")
              + (warning ? " · 请在设置中核对数据" : ""))
    }

    var body: some View {
        let google = store.gemini.trend
        let now = Date()
        let window = UsageWindow(hourly: hourly, now: now, openAI: record?.value ?? [],
                                 gemini: (hourly ? google?.value.hourly : google?.value.weekly) ?? [])
        let weekHint = Self.googleWeekHint(hourly: hourly, current: window.geminiTotal,
            weekly: google?.value.weekly ?? [], now: now, blocked: googleError || store.googleRefreshing)
        VStack(alignment: .leading, spacing: narrow ? 3 : 4) {
            HStack(spacing: narrow ? 5 : 10) {
                if !narrow { Text("Token 消耗").fontWeight(.medium) }
                legend("OpenAI", openBar, total: window.openTotal, warning: openError, date: record?.date)
                legend("Gemini", geminiBar, total: window.geminiTotal, warning: googleError || google?.value.note != nil,
                       date: google?.date, empty: googleEmptyText, weekHint: weekHint)
                Spacer(minLength: 0)
                Button { setHourly(!hourly) } label: {
                    HStack(spacing: 3) {
                        Text(narrow ? (hourly ? "24h" : "7d") : (hourly ? "24小时" : "7天"))
                        Image(systemName: "arrow.left.arrow.right")
                    }.foregroundStyle(.cyan)
                }.buttonStyle(.plain).help("切换 24 小时 / 7 天，含当前时段，按 UTC 对齐")
            }.font(.system(size: narrow ? 8 : 9)).foregroundStyle(muted).lineLimit(1).minimumScaleFactor(0.72)

            if window.openTotal != nil || window.geminiTotal != nil {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(window.slots) { slot in
                        let label = description(slot)
                        GeometryReader { geo in
                            let width = min(18, geo.size.width * 0.34)
                            HStack(alignment: .bottom, spacing: min(2, geo.size.width * 0.08)) {
                                bar(slot.openAI, peak: window.peak, width: width, color: openBar)
                                bar(slot.gemini, peak: window.peak, width: width, color: geminiBar)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle()).help(label)
                        .accessibilityElement(children: .ignore).accessibilityLabel(label)
                    }
                }
                .frame(height: height)
                .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.24)).frame(height: 0.7).allowsHitTesting(false) }
            } else {
                Text(openError || googleError ? "趋势读取失败 · 查看设置" : weekHint != nil ? "24 小时内暂无统计" : "暂无 Token 统计")
                    .font(.system(size: 9)).foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: height)
            }
        }
    }

    private func bar(_ count: Int64?, peak: Int64, width: CGFloat, color: Color) -> some View {
        let value = count ?? 0
        let h = value > 0 ? max(1.3, height * CGFloat(value) / CGFloat(peak)) : 0
        return RoundedRectangle(cornerRadius: min(width / 2, 1.6), style: .continuous)
            .fill(color).frame(width: width, height: h)
    }

    private func description(_ slot: UsageWindow.Slot) -> String {
        let raw = slot.id.ISO8601Format()
        let time = hourly ? String(raw.prefix(16)).replacingOccurrences(of: "T", with: " ") : String(raw.prefix(10))
        func value(_ count: Int64?) -> String { count.map { $0.formatted() + " Token" } ?? "无统计" }
        return "\(time) UTC\nOpenAI  \(value(slot.openAI))\nGemini  \(value(slot.gemini))"
    }
}
