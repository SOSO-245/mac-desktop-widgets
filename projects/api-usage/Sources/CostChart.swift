import SwiftUI
import Charts

/// Daily billed cost, not a balance difference. Missing buckets are left absent.
struct CostChart: View {
    let points: [CostPoint]
    var height: CGFloat = 42
    var currency: String { points.contains { $0.currency == "USD" } ? "USD" : points.first?.currency ?? "USD" }
    var values: [CostPoint] { points.filter { $0.currency == currency } }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if values.isEmpty {
                HStack(spacing: 5) { Image(systemName: "chart.xyaxis.line"); Text("等待本月费用数据") }
                    .font(.system(size: 9)).foregroundStyle(muted).frame(maxWidth: .infinity, minHeight: height)
            } else {
                Chart(values) { p in
                    LineMark(x: .value("日期", p.day), y: .value("费用", NSDecimalNumber(decimal: p.amount).doubleValue))
                        .interpolationMethod(.monotone).lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round)).foregroundStyle(mint)
                    if values.count == 1 {
                        PointMark(x: .value("日期", p.day), y: .value("费用", NSDecimalNumber(decimal: p.amount).doubleValue)).symbolSize(20).foregroundStyle(mint)
                    }
                }
                .chartXAxis(.hidden).chartYAxis(.hidden).frame(height: height)
                .chartYScale(domain: .automatic(includesZero: true))
                HStack { Text("本月每日消耗 · \(currency)"); Spacer(); Text("官网明细 ↗") }.font(.system(size: 8)).foregroundStyle(muted)
            }
        }.accessibilityLabel("OpenAI 本月每日费用趋势，点击打开官方用量页")
    }
}
