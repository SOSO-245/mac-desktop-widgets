import Foundation

/// Prices per million tokens, USD. Standard GenerateContent, ordinary context.
/// https://ai.google.dev/gemini-api/docs/pricing  (checked 2026-12-16)
struct GeminiPrice {
    let input: Decimal
    let text: Decimal
    let image: Decimal?
    let audio: Decimal?
    init(_ input: Decimal, _ text: Decimal, image: Decimal? = nil, audio: Decimal? = nil) {
        self.input = input; self.text = text; self.image = image; self.audio = audio
    }
    static func rate(_ model: String, at hour: Date) -> Self? {
        let key = model.lowercased().replacingOccurrences(of: "^models/", with: "", options: .regularExpression)
        switch key {
        case "gemini-4-carbon": return Self(4,20)
        case "gemini-4-neon": return Self(3,15)
        case "gemini-4-hydrogen": return Self(1.5,7.5)
        case "gemini-3.8-flash", "gemini-3.6-flash":
            return hour.timeIntervalSince1970 < 1798761600 ? Self(0.75,3.75) : Self(1.5,7.5)
        case "gemini-3.5-flash-lite": return Self(0.30,2.50)
        case "gemini-3.1-flash-lite", "gemini-3.1-flash-lite-preview": return Self(0.25,1.5)
        case "gemini-3.1-pro-preview", "gemini-3.1-pro-preview-customtools": return Self(2,12)
        case "gemini-3-flash-preview": return Self(0.50,3)
        case "gemini-2.5-flash-lite": return Self(0.10,0.40)
        case "gemini-2.5-flash": return Self(0.30,2.50)
        case "gemini-2.5-pro": return Self(1.25,10)
        case "gemini-nano-banana-3", "gemini-nano-banana-2.1": return Self(1.5,7.5,image:30)
        case "gemini-3.1-flash-image", "gemini-3.1-flash-image-preview": return Self(0.5,3,image:60)
        case "gemini-3.1-flash-lite-image": return Self(0.25,1.50,image:30)
        case "gemini-3-pro-image", "gemini-3-pro-image-preview": return Self(2,12,image:120)
        case "gemini-2.5-flash-image": return Self(0.30,2.50,image:30)
        case "gemini-3.1-flash-tts-preview": return Self(1,0,audio:20)
        case "gemini-2.5-flash-preview-tts": return Self(0.50,0,audio:10)
        case "gemini-2.5-pro-preview-tts": return Self(1,0,audio:20)
        default: return nil
        }
    }
    func output(_ modality: String) -> Decimal? {
        switch modality.lowercased() {
        case "text", "thinking", "thought", "modality_text": return text > 0 ? text : nil
        case "image", "modality_image": return image
        case "audio", "modality_audio": return audio
        case "", "unspecified", "modality_unspecified": return image == nil && audio == nil ? text : nil
        default: return nil
        }
    }
}

/// Each key covers one model and UTC hour. New readings replace that hour, never add a
/// rolling-window sum. The two confirmed amounts stay separate from this journal.
struct GeminiLedger: Codable {
    let project: String
    let anchor: Date
    struct Charge: Codable {
        let usd: Decimal
        let warning: String?
    }
    private(set) var charges: [String: Charge] = [:]
    private(set) var checked: Date?
    private(set) var gap = false
    private(set) var missing = false
    var totalUSD: Decimal { charges.values.reduce(Decimal.zero) { $0 + $1.usd } }
    var warning: String? {
        if gap { return "离线超过补查范围，请校准两笔余额" }
        if missing { return "部分时段未上报，已保留上次估算" }
        return charges.values.compactMap(\.warning).sorted().first
    }
    var queryStart: Date {
        // Always request an entire first hour. Chart history supplies at least six full days.
        let from = max(anchor, (checked ?? anchor).addingTimeInterval(-86400))
        return Date(timeIntervalSince1970: floor(from.timeIntervalSince1970/3600)*3600)
    }
    private struct Bucket {
        var paid: Decimal = 0
        var free: Decimal = 0
        var output: [String:Decimal] = [:]
    }
    mutating func correct(_ trend: GoogleTrend, at time: Date) {
        guard let from = trend.meteringStart, let points = trend.metering,
              time >= anchor, time >= (checked ?? anchor), from < time else { return }
        if from > max(anchor, checked ?? anchor) { gap = true }
        var groups = [String: Bucket]()
        let firstHour = floor(from.timeIntervalSince1970 / 3600) * 3600
        let fullStart = firstHour < from.timeIntervalSince1970 && from > anchor ? firstHour + 3600 : firstHour
        for point in points where point.end > anchor && point.end > from && point.end <= time && point.tokens >= 0 {
            let hour = (ceil(point.end.timeIntervalSince1970 / 3600) - 1) * 3600
            guard hour >= fullStart else { continue }
            let id = String(Int(hour)) + "/" + point.model
            let amount = Decimal(point.tokens)
            switch point.kind {
            case "paid": groups[id,default:Bucket()].paid += amount
            case "free": groups[id,default:Bucket()].free += amount
            case "output": groups[id,default:Bucket()].output[point.modality,default:0] += amount
            default: continue
            }
        }
        missing = charges.keys.contains { id in
            guard let hour = Double(id.prefix { $0 != "/" }) else { return true }
            return hour >= fullStart && groups[id] == nil
        }
        for (id,b) in groups {
            guard let slash = id.firstIndex(of:"/"), let hour = Double(id[..<slash]) else { continue }
            let model = String(id[id.index(after: slash)...])
            var sum: Decimal = 0
            var warning: String?
            if b.paid == 0 && b.free > 0 {
                // Output has no tier. Never charge a free-only bucket.
            } else if b.paid == 0 && b.output.values.contains(where: { $0 > 0 }) {
                warning = "输出缺少付费档位，等待补报"
            } else if let price = GeminiPrice.rate(model,at:Date(timeIntervalSince1970:hour)) {
                sum = b.paid * price.input
                if b.free > 0 && b.paid > 0 {
                    warning = "免费与付费混用，暂不计该小时输出"
                } else {
                    if b.paid > 0 && b.output.isEmpty { warning = "缺少输出，暂按已知输入估算" }
                    for (mode,n) in b.output where n > 0 {
                        if let unit = price.output(mode) { sum += unit * n }
                        else { warning = "部分输出类型未定价" }
                    }
                }
            } else { warning = "缺少模型价格 · " + String(model.prefix(56)) }
            var usd = sum / 1_000_000
            if warning != nil, let old = charges[id] { usd = max(usd, old.usd) }
            charges[id] = Charge(usd:usd,warning:warning)
        }
        checked = time
    }
}

extension GeminiCache {
    // ECB reference 2026-12-01, 174.37 JPY / 1.0907 USD per EUR. Not Google's settlement rate.
    static let defaultJPY: Decimal = 159.8698
    var activeLedger: GeminiLedger? {
        guard let ledger, ledger.project == project, let grant, let balance,
              grant.date == ledger.anchor, balance.date == ledger.anchor,
              grant.value.currency == balance.value.currency, ["JPY","USD"].contains(grant.value.currency) else { return nil }
        return ledger
    }
    var localEstimate: Decimal? {
        guard let active = activeLedger, active.checked != nil, !active.charges.isEmpty,
              let p = balance?.value, p.amount > 0 else { return nil }
        return active.totalUSD * (p.currency == "USD" ? 1 : (yenPerDollar ?? Self.defaultJPY))
    }
    var shownGrant: GeminiBalance? {
        guard let g = grant?.value, let spent = localEstimate else { return grant?.value }
        return GeminiBalance(amount:max(0,g.amount - spent),currency:g.currency)
    }
    var shownPrepay: GeminiBalance? {
        guard let p = balance?.value, let g = grant?.value, let spent = localEstimate else { return balance?.value }
        return GeminiBalance(amount:max(0,p.amount - max(0,spent - g.amount)),currency:p.currency)
    }
    mutating func bindEstimate(project target: String) {
        guard let grant, let balance, grant.date == balance.date, grant.value.currency == balance.value.currency,
              ["JPY","USD"].contains(grant.value.currency) else { return }
        if ledger == nil { ledger = GeminiLedger(project:target,anchor:grant.date) }
    }
    mutating func applyTrend(_ value: GoogleTrend, at now: Date) {
        if var l = activeLedger {
            l.correct(value,at:now)
            ledger = l
        }
        var chart = value
        chart.metering = nil
        trend = Record(value:chart,date:now,period:nil)
    }
    mutating func calibrate(_ g: GeminiBalance, _ p: GeminiBalance, at date: Date, newReference: Bool) {
        grant = Record(value:g,date:date,period:nil)
        balance = Record(value:p,date:date,period:nil)
        lastStudioRead = date
        if newReference || prepaidReference?.currency != p.currency || (prepaidReference?.amount ?? 0) < p.amount {
            prepaidReference = p.amount > 0 ? p : nil
        }
        ledger = nil
        if let project { bindEstimate(project:project) }
    }
}

extension GeminiBalance {
    var shortEstimate: String {
        var n = amount, rounded = Decimal()
        NSDecimalRound(&rounded,&n,2,.plain)
        if amount > 0 && rounded == 0 { return currency == "JPY" ? "<JP¥0.01" : "<$0.01" }
        return GeminiBalance(amount:rounded,currency:currency).displayText
    }
}
