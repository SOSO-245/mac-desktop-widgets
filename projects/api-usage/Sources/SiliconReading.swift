import Foundation
struct SiliconAmount: Codable, Equatable { let amount: Decimal; let currency: String }
struct SiliconPageReading {
    let kind: String; let value: SiliconAmount; let period: String?
    static func currentMonth(at date: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "%04d-%02d", parts.year!, parts.month!)
    }

    static func currentBill(_ raw: [String:Any], url: URL?, at date: Date = Date()) throws -> Self {
        let bill = try parse(raw, url: url)
        guard bill.kind == "monthly", bill.period == currentMonth(at: date) else {
            throw APIProblem(message: "账单月份与当前月份不符，保留上次记录")
        }
        return bill
    }

    static func pageScript(selectMonthly: Bool = false) -> String {
        let selection = selectMonthly ? "true" : "false"
        return #"""
        (() => {
            const visible = e => e?.getClientRects().length > 0 && getComputedStyle(e).visibility === 'visible';
            const text = e => (e?.innerText || '').replace(/\s+/g, ' ').trim();
            const authenticated = [...document.querySelectorAll('a[href]')].some(e =>
                visible(e) && e.origin === location.origin && e.pathname === '/me/bills');
            const result = {authenticated, values: [], selectedMonthly: false};
            if (!authenticated || location.origin !== 'https://cloud.siliconflow.cn') return result;

            if (location.pathname === '/me/expensebill') {
                result.values = [...document.querySelectorAll('[role="tab"]')]
                    .filter(e => visible(e) && /^余额\s*¥/.test(text(e)))
                    .map(e => ({kind:'balance',text:text(e)}));
            } else if (location.pathname === '/me/bills') {
                const month = [...document.querySelectorAll('input[placeholder="选择月份"]')].filter(visible);
                const busy = [...document.querySelectorAll('[aria-busy="true"], [role="progressbar"], .ant-spin-spinning, .arco-spin-loading')]
                    .some(visible);
                if (busy) return result;
                if (month.length === 0 && \#(selection)) {
                    const controls = [...document.querySelectorAll('button, label, [role="tab"], [role="radio"]')]
                        .filter(e => visible(e) && !e.matches(':disabled, [aria-disabled="true"]') && text(e) === '按月');
                    const outer = controls.filter(e => !controls.some(other => other !== e && other.contains(e)));
                    if (outer.length === 1) {
                        outer[0].click();
                        result.selectedMonthly = true;
                    }
                    return result;
                }
                const leaves = [...document.querySelectorAll('span,div,p')]
                    .filter(e => e.children.length === 0 && visible(e));
                const labels = leaves.filter(e => text(e) === '账单金额');
                const filters = leaves.filter(e => text(e) === '请选择产品');
                if (month.length === 1 && labels.length === 1) {
                    const label = labels[0];
                    const candidates = [label.nextElementSibling,
                        label.parentElement?.children.length === 1 ? label.parentElement.nextElementSibling : null]
                        .filter(visible).map(text).filter(t => /^[¥￥]\s*-?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?$/.test(t));
                    const amounts = [...new Set(candidates)];
                    if (amounts.length === 1) result.values = [{
                        kind:'monthly', text:amounts[0], period:month[0].value, unfiltered:filters.length === 1
                    }];
                }
            }
            return result;
        })()
        """#
    }

    static func parse(_ raw: [String:Any], url: URL?) throws -> Self {
        guard url?.scheme == "https", url?.host == "cloud.siliconflow.cn",
              raw["authenticated"] as? Bool == true,
              let rows = raw["values"] as? [[String:Any]], rows.count == 1,
              let row = rows.first, let kind = row["kind"] as? String, let text = row["text"] as? String else { throw APIProblem(message: "页面尚未就绪或字段不唯一，保留缓存") }
        let pattern: String; let period: String?
        if kind == "balance", url?.path == "/me/expensebill" {
            pattern = #"^余额\s*¥\s*(-?[0-9]+(?:\.[0-9]+)?)(?:…|\.\.\.)?\s*[（(]剩余可透支额度\s*¥\s*[0-9]+(?:\.[0-9]+)?[）)]$"#
            period = nil
        } else if kind == "monthly", url?.path == "/me/bills", row["unfiltered"] as? Bool == true,
                  let month = row["period"] as? String, month.range(of: #"^20[0-9]{2}-(?:0[1-9]|1[0-2])$"#, options: .regularExpression) != nil {
            pattern = #"^[¥￥]\s*(-?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?)$"#; period = month
        } else { throw APIProblem(message: "请打开余额页，或选择无产品筛选的按月账单") }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let regex = try NSRegularExpression(pattern: pattern)
        guard let match = regex.firstMatch(in: clean, range: NSRange(clean.startIndex...,in: clean)),
              let range = Range(match.range(at: 1), in: clean),
              let amount = Decimal(string: clean[range].replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX")) else { throw APIProblem(message: "网页金额格式变化，保留缓存并等待重新核对") }
        return Self(kind: kind, value: SiliconAmount(amount: amount, currency: "CNY"), period: period)
    }
}
