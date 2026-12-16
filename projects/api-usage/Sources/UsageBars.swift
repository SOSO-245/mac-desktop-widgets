import SwiftUI

let openBar = Color(red: 0.59, green: 0.46, blue: 1)
let geminiBar = Color(red: 1, green: 0.70, blue: 0.34)

struct UsageBars: View {
    @ObservedObject var store: Store
    var height: CGFloat = 40
    var narrow = false
    @AppStorage("chartRange") private var range = "24h"

    private var hourly: Bool { range == "24h" }
    private var record: Record<[UsagePoint]>? { hourly ? store.snapshot.hourly : store.snapshot.weekly }
    private var openError: Bool { store.errors[hourly ? "history24" : "history7"] != nil || store.errors["openai"] != nil }
    private var googleError: Bool { store.errors["googleUsage"] != nil || store.errors["googleAuth"] != nil }

    private func legend(_ name: String, _ color: Color, total: Int64?, warning: Bool, date: Date?) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 5, height: 5)
            Text(name)
            if !narrow { Text(total.map(compact) ?? "—").monospacedDigit().foregroundStyle(.white) }
            if warning { Image(systemName: "exclamationmark.circle").foregroundStyle(.orange) }
        }
        .help(name + " · " + (date.map { "最后更新 " + $0.formatted() } ?? "暂无统计")
              + (warning ? " · 请在设置中核对数据" : ""))
    }

    var body: some View {
        let google = store.gemini.trend
        let window = UsageWindow(hourly: hourly, now: Date(), openAI: record?.value ?? [],
                                 gemini: (hourly ? google?.value.hourly : google?.value.weekly) ?? [])
        VStack(alignment: .leading, spacing: narrow ? 3 : 4) {
            HStack(spacing: narrow ? 5 : 10) {
                if !narrow { Text("Token 消耗").fontWeight(.medium) }
                legend("OpenAI", openBar, total: window.openTotal, warning: openError, date: record?.date)
                legend("Gemini", geminiBar, total: window.geminiTotal, warning: googleError || google?.value.note != nil, date: google?.date)
                Spacer(minLength: 0)
                Button { range = hourly ? "7d" : "24h" } label: {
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
                Text(openError || googleError ? "趋势读取失败 · 查看设置" : "暂无 Token 统计")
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
