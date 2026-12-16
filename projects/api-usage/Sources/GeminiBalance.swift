import Foundation

struct GeminiBalance: Codable, Equatable {
    let amount: Decimal
    let currency: String

    var displayText: String {
        guard currency == "JPY" else { return money(amount, currency) }
        return "JP¥" + amount.formatted(.number.locale(Locale(identifier: "en_US")).precision(.fractionLength(0...9)))
    }

    private static let symbols: [String: [String]] = [
        "$": ["USD", "CAD", "AUD", "NZD", "SGD", "HKD", "TWD"], "US$": ["USD"], "美元": ["USD"],
        "CA$": ["CAD"], "A$": ["AUD"], "NZ$": ["NZD"], "S$": ["SGD"], "HK$": ["HKD"], "NT$": ["TWD"],
        "¥": ["CNY", "JPY"], "CN¥": ["CNY"], "人民币": ["CNY"], "JP¥": ["JPY"], "日元": ["JPY"],
        "€": ["EUR"], "欧元": ["EUR"], "£": ["GBP"], "英镑": ["GBP"], "₹": ["INR"], "₩": ["KRW"], "R$": ["BRL"]
    ]

    static func parse(_ text: String, currency: String) throws -> GeminiBalance {
        try parseAmount(text, currency: currency, grant: false)
    }

    static func parseGrant(_ text: String, currency: String) throws -> GeminiBalance {
        try parseAmount(text, currency: currency, grant: true)
    }

    private static func parseAmount(_ text: String, currency: String, grant: Bool) throws -> GeminiBalance {
        let code = currency.uppercased()
        guard code.utf8.count == 3, !["XXX", "XTS"].contains(code),
              Locale.Currency.isoCurrencies.contains(where: { $0.identifier == code }) else {
            throw APIProblem(message: "请选择有效的三位币种代码")
        }
        let invalid = APIProblem(message: grant ? "请单独填写一笔非负的 GCP 赠金，金额格式如 1,234.56" : "请只填写一笔预付余额，金额格式如 1,234.56")
        guard text.utf8.count <= 512 else { throw invalid }
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "￥", with: "¥")

        // 只允许当前字段的一个明确标签，不能将「赠金余额」认作可抵扣的 GCP 赠金。
        let label = grant ? #"(?:(?:符合条件的 *)?GCP *赠金|ELIGIBLE GCP CREDITS?)"#
                          : #"(?:AVAILABLE (?:CREDITS?|BALANCE)|(?:PREPAY|PREPAID)(?: CREDITS?)? BALANCE|预付(?:费|款)?余额|可用余额)"#
        if let prefix = value.range(of: #"^\#(label) *[:：]? *"#, options: .regularExpression) {
            value.removeSubrange(prefix)
        } else if grant, let suffix = value.range(of: #" *\#(label)$"#, options: .regularExpression) {
            value.removeSubrange(suffix)
        }
        let unit = "(?:[A-Z]{3}|" + symbols.keys.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") + ")"
        let number = #"(?:[0-9]{1,12}|[1-9][0-9]{0,2}(?:,[0-9]{3}){1,3})(?:\.[0-9]{1,9})?"#
        let pattern = #"^([+-]?) *(\#(unit))? *([+-]?) *(\#(number)) *(\#(unit))?$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { throw invalid }
        func part(_ index: Int) -> String {
            Range(match.range(at: index), in: value).map { String(value[$0]) } ?? ""
        }
        for marker in [part(2), part(5)] where !marker.isEmpty {
            guard marker == code || symbols[marker]?.contains(code) == true else {
                throw APIProblem(message: grant ? "GCP 赠金币种与所选币种不符，请核对后再保存" : "余额币种与所选币种不符，请核对后再保存")
            }
        }
        let sign = part(1) + part(3)
        guard sign.count <= 1, !(grant && sign == "-"),
              let amount = Decimal(string: part(4).replacingOccurrences(of: ",", with: ""),
                                                    locale: Locale(identifier: "en_US_POSIX")) else { throw invalid }
        return GeminiBalance(amount: sign == "-" ? -amount : amount, currency: code)
    }
}
