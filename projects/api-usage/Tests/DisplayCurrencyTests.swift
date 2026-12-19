import Foundation

@main struct DisplayCurrencyTests {
    static func main() {
        var count = 0
        func check(_ result: Bool, _ name: String) {
            count += 1
            precondition(result, name)
        }
        func decimal(_ text: String) -> Decimal {
            Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))!
        }
        let original = DisplayCurrency()
        let cny = DisplayCurrency(code: "CNY")
        let jpy = DisplayCurrency(code: "JPY")
        let usd = DisplayCurrency(code: "USD")
        check(original.converted(123, "JPY") == (123, "JPY"), "default is native currency")
        check(cny.converted(7, "CNY") == (7, "CNY"), "identity")
        check(cny.converted(10, "USD") == (70, "CNY"), "USD → CNY")
        check(cny.converted(160, "JPY") == (7, "CNY"), "JPY → CNY")
        check(jpy.converted(7, "CNY") == (160, "JPY"), "CNY → JPY")
        check(jpy.converted(-2, "USD") == (-320, "JPY"), "USD → JPY deficit")
        check(usd.converted(-14, "CNY") == (-2, "USD"), "CNY → USD deficit")
        check(usd.converted(400, "JPY") == (decimal("2.5"), "USD"), "JPY → USD")
        check(jpy.converted(0, "CNY") == (0, "JPY"), "known zero")
        check(jpy.converted(12, "EUR") == (12, "EUR"), "unsupported source remains native")
        check(DisplayCurrency(code: "EUR", cny: .nan, jpy: 0) == original, "bad settings fall back")
        check(DisplayCurrency(code: "USD", cny: 1_000_001, jpy: decimal("1.0000001")) == usd, "bounds")
        check(usd.text(-7, "CNY") == "-$1.00", "signed amount")
        check(jpy.text(10, "USD") == "JP¥1,600.00", "distinct yen symbol")
        check(cny.text(0, "USD") == "¥0.00", "zero")
        check(cny.text(1, "JPY") == "¥0.04", "round at display only")
        check(cny.text(decimal("20.18"), "USD") == "¥141.26", "decimal precision")
        check(cny.text(decimal("1.005"), "CNY") == "¥1.01", "round half up")
        check(usd.text(1, "JPY") == "<$0.01", "tiny positive")
        check(usd.text(-1, "JPY") == ">-$0.01", "tiny deficit")
        check(usd.text(.nan, "USD") == "—", "invalid amount")
        check(jpy.text(7, "EUR") == "EUR 7.00", "unknown source label")
        for value in ["0.000001", "7.123456", "160", "1000000", "1000000.000000"] {
            check(DisplayCurrency.parseRate(value) == decimal(value), "valid rate " + value)
        }
        for value in ["", "0", "-2", "+1", ".", ".2", "7.", "7.1.1", "1.0000000", "0.0000001",
                      "7x", "7\n", " 7", "7 ", "1,000", "7e2", "NaN", "∞", "1000000.000001", "1000001"] {
            check(DisplayCurrency.parseRate(value) == nil, "invalid rate " + value)
        }
        let name = "DisplayCurrencyTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        // Registration is process-local. No test preferences are written to disk.
        check(DisplayCurrency(defaults: defaults) == original, "new domain")
        defaults.register(defaults: ["apiDisplayCurrency": "CNY", "apiUSDToCNY": "7.25", "apiUSDToJPY": "150"])
        let saved = DisplayCurrency(defaults: UserDefaults(suiteName: name)!)
        check(saved.converted(300, "JPY") == (decimal("14.5"), "CNY"), "reload custom rates")
        defaults.register(defaults: ["apiUSDToCNY": "7.1x"])
        check(DisplayCurrency(defaults: defaults) == DisplayCurrency(code: "CNY", jpy: 150),
              "bad rate doesn't reset valid preferences")
        check(defaults.persistentDomain(forName: name)?.isEmpty ?? true, "reading does not write preferences")
        print("PASS \(count) display currency checks")
    }
}
