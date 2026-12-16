import Foundation

/// Both series use the same UTC slots. Absent readings remain distinct from reported zero.
struct UsageWindow {
    struct Slot: Identifiable {
        let id: Date
        let openAI: Int64?
        let gemini: Int64?
    }

    let slots: [Slot]
    let peak: Int64
    let openTotal: Int64?
    let geminiTotal: Int64?

    init(hourly: Bool, now: Date, openAI: [UsagePoint], gemini: [UsagePoint]) {
        let step: TimeInterval = hourly ? 3600 : 86400
        let count = hourly ? 24 : 7
        let first = floor(now.timeIntervalSince1970 / step) - Double(count - 1)
        func index(_ points: [UsagePoint]) -> [Int: Int64] {
            var result: [Int: Int64] = [:]
            for p in points where p.tokens >= 0 && p.date <= now {
                let offset = floor(p.date.timeIntervalSince1970 / step) - first
                guard offset >= 0, offset < Double(count) else { continue }
                // Providers return one total per slot. A repeated sample replaces its previous value.
                result[Int(offset)] = p.tokens
            }
            return result
        }
        func total(_ table: [Int: Int64]) -> Int64? {
            guard !table.isEmpty else { return nil }
            var total: Int64 = 0
            for n in table.values {
                let sum = total.addingReportingOverflow(n)
                guard !sum.overflow else { return nil }
                total = sum.partialValue
            }
            return total
        }
        let a = index(openAI), g = index(gemini)
        peak = max(1, a.values.max() ?? 0, g.values.max() ?? 0)
        openTotal = total(a)
        geminiTotal = total(g)
        slots = (0..<count).map { i in
            Slot(id: Date(timeIntervalSince1970: (first + Double(i)) * step),
                 openAI: a[i], gemini: g[i])
        }
    }
}
