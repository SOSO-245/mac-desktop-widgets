import Foundation

@main struct GeminiBalanceTests {
    static func main() throws {
        var count = 0
        func accept(_ text: String, _ expected: String, _ code: String = "USD") throws {
            let result = try GeminiBalance.parse(text, currency: code)
            precondition(result.amount == Decimal(string: expected, locale: Locale(identifier: "en_US_POSIX")))
            precondition(result.currency == code.uppercased())
            count += 1
        }
        func reject(_ text: String, _ code: String = "USD") {
            do {
                _ = try GeminiBalance.parse(text, currency: code)
                preconditionFailure("意外接受了无效输入")
            } catch let error as APIProblem {
                precondition(!error.message.isEmpty && !error.message.contains("PRIVATE"))
                count += 1
            } catch { preconditionFailure("预期收到 APIProblem") }
        }

        try accept("0", "0")
        try accept("  $0.00\n", "0")
        try accept("Available credits US$12.34", "12.34")
        try accept("Available credits:\nUS$\u{00a0}1,234.56", "1234.56")
        try accept("Prepay balance −$5.25", "-5.25")
        try accept("prepaid credit balance: $-12.10005 USD", "-12.10005", "usd")
        try accept("预付费余额： 12.34 美元", "12.34")
        try accept("预付余额 ￥1,000.00", "1000", "CNY")
        try accept("预付款余额: ¥-10", "-10", "JPY")
        try accept("可用余额：人民币 0", "0", "CNY")
        try accept("999,999,999,999.999999999", "999999999999.999999999")
        try accept("−0.000000001", "-0.000000001")
        try accept("EUR +1.56", "1.56", "EUR")
        try accept("€1,200.50", "1200.50", "EUR")
        try accept("£5", "5", "GBP")
        try accept("12.00 CHF", "12", "CHF")
        try accept("₹ 57.8", "57.8", "INR")
        try accept("HK$120", "120", "HKD")
        for text in [
            "", " ", "USD", ".", "1.", "1e3", "NaN", "Infinity", "12.34…", "12 34", "--1", "+$-2",
            "1,00", "1,23,456.78", "12,3456", "1.234,56", "1,,234", "0,123", "1234,567", "12.34.5",
            "1234567890123", "1,000,000,000,000", "0.1234567890", "1\u{0000}", String(repeating: " ", count: 512) + "0",
            "$1 $1", "$0.00\n$2", "Available credits $12.34 Spending $7", "余额 $12.34 $0.00",
            "Spending $2", "Top-up $4", "Bonus credits $5", "赠金余额 $5", "赠金 $5", "充值金额 55",
            "PRIVATE $5", "12.34元/月", "12.34%", "USD 12.34 CNY", "€5", "¥5", "CAD 0", "12.34 EUR"
        ] { reject(text) }
        reject("US$12.34", "CAD")
        reject("JP¥15", "CNY")
        reject("$0", "EUR")
        for code in ["", "ZZZ", "XXX", "XTS", "US", "US D"] { reject("10", code) }
        let original = try GeminiBalance.parse("US$-9.85", currency: "USD")
        let decoded = try JSONDecoder().decode(GeminiBalance.self, from: JSONEncoder().encode(original))
        precondition(decoded == original)
        count += 1

        func grant(_ text: String, _ expected: String, _ display: String) throws {
            let result = try GeminiBalance.parseGrant(text, currency: "JPY")
            precondition(result.currency == "JPY" && result.amount == Decimal(string: expected, locale: Locale(identifier: "en_US_POSIX")))
            precondition(result.displayText == display)
            count += 1
        }
        try grant("JP¥3,456", "3456", "JP¥3,456")
        try grant("0.00", "0", "JP¥0")
        try grant("GCP 赠金：JP￥5,678.9100", "5678.91", "JP¥5,678.91")
        try grant("符合条件的 GCP 赠金\nJP¥3,456", "3456", "JP¥3,456")
        try grant("符合条件的GCP赠金 1,001 日元", "1001", "JP¥1,001")
        try grant("Eligible GCP credits: JPY 1,234.0500", "1234.05", "JP¥1,234.05")
        try grant("JP¥+0.000000001\nEligible GCP credits", "0.000000001", "JP¥0.000000001")
        try grant("JP¥56 符合条件的 GCP 赠金", "56", "JP¥56")
        try grant("999,999,999,999.123456789", "999999999999.123456789", "JP¥999,999,999,999.123456789")
        let usd = try GeminiBalance.parseGrant("Eligible GCP credits US$12.34", currency: "USD")
        precondition(usd.displayText == money(usd.amount, "USD"))
        let prepaid = try GeminiBalance.parse("JP¥-1,234.0000", currency: "JPY")
        precondition(prepaid.displayText == "JP¥-1,234")
        count += 2
        reject("GCP 赠金 JP¥100", "JPY")
        reject("Eligible GCP credits $1")
        for text in [
            "赠金余额 JP¥50", "JP¥50 赠金余额", "赠金 JP¥1", "赠金余额：1", "可用余额 JP¥1",
            "预付余额 2", "Available credits JP¥2", "Prepay balance 12", "Bonus credits 27",
            "JP¥5 JP¥5", "GCP 赠金 JP¥1 预付余额 JP¥2", "GCP 赠金 JP¥1 GCP 赠金", "GCP 赠金",
            "−1", "-JP¥20", "JP¥-30", "GCP 赠金 -10", "GCP 赠金 1,23", "Eligible GCP credits $1",
            "GCP 赠金 12.00 CNY", "符合条件的 GCP 赠金 CN¥10", "PRIVATE 100"
        ] {
            do {
                _ = try GeminiBalance.parseGrant(text, currency: "JPY")
                preconditionFailure("意外接受了无效赠金")
            } catch let error as APIProblem {
                precondition(!error.message.isEmpty && !error.message.contains("PRIVATE"))
                count += 1
            }
        }
        print("PASS \(count) Gemini 预付余额、GCP 赠金与币种检查")
    }
}
