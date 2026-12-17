import Foundation
struct SiliconAmount: Codable, Equatable { let amount: Decimal; let currency: String }

extension Snapshot {
    mutating func recordSilicon(_ reading: SiliconPageReading, at now: Date = Date()) {
        let record = Record(value: reading.value, date: now, period: reading.period)
        if reading.kind == "balance" {
            siliconBalance = record
        } else if reading.kind == "monthly", let period = reading.period {
            if period == SiliconPageReading.currentMonth(at: now) {
                siliconMonthly = record
            } else {
                siliconOtherMonth = record
            }
        }
    }
}

/// Never describe raw WebKit results. Only these finite categories and
/// structural counts may appear in a diagnostic line.
struct SiliconBillProbe: Equatable {
    enum Phase: String {
        case unknown, origin, route, navigation, busy, expand, menu, select, month, product, label, amount, sample, wrongMonth, script
    }
    let phase: Phase
    private static let counters = ["links", "controls", "months", "products", "labels", "amounts",
                                   "hidden", "inputs", "tabs", "monthWords", "dayWords", "frames",
                                   "daySelect", "expanded", "linked", "menus", "options", "native", "trigger"]
    private let counts: [Int]

    init(_ raw: [String:Any] = [:], phase override: Phase? = nil) {
        phase = override ?? Phase(rawValue: raw["phase"] as? String ?? "") ?? .unknown
        counts = Self.counters.map { key in
            min(2, max(0, raw[key] as? Int ?? 0))
        }
    }

    var summary: String {
        return phase.rawValue + " " + zip(Self.counters, counts).map { name, value in
            name + "=" + (value == 2 ? "2+" : String(value))
        }.joined(separator: " ")
    }

    var hint: String {
        switch phase {
        case .origin, .route: return "官网未进入账单页"
        case .navigation: return "未找到已登录的账单入口"
        case .busy: return "官网仍在加载账单"
        case .expand, .menu, .select, .month: return "未切换到按月账单"
        case .wrongMonth: return "请在账单页选择北京时间的本月"
        case .product: return "请确认账单未筛选产品"
        case .label, .amount: return "账单金额未能唯一识别"
        case .sample: return "账单金额尚未稳定"
        default: return "官网账单尚未就绪"
        }
    }
}

struct SiliconBillCheck {
    private var pending: SiliconPageReading?
    private var selections = 0
    private var openings = 0
    private var lastOpening = -4
    private var lastSelection = -3
    private var reentered = false

    mutating func reenterIfHome(_ url: URL) -> Bool {
        guard !reentered, SiliconPageReading.isConsole(url),
              ["", "/", "/me", "/me/"].contains(url.path) else { return false }
        reentered = true
        pending = nil
        return true
    }

    func maySelect(at tick: Int) -> Bool { selections < 3 && tick - lastSelection >= 3 }
    func mayOpen(at tick: Int) -> Bool { openings < 2 && tick - lastOpening >= 4 && maySelect(at: tick) }
    mutating func opened(at tick: Int) {
        lastOpening = tick
        openings += 1
        pending = nil
    }
    mutating func selected(at tick: Int) {
        lastSelection = tick
        selections += 1
        pending = nil
    }

    mutating func confirms(_ next: SiliconPageReading?) -> Bool {
        defer { pending = next }
        guard let next, let pending else { return false }
        return next.kind == pending.kind && next.period == pending.period && next.value == pending.value
    }
}

struct SiliconPageReading {
    let kind: String; let value: SiliconAmount; let period: String?

    static func isConsole(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "cloud.siliconflow.cn" && (url.port == nil || url.port == 443)
            && url.user == nil && url.password == nil
    }
    static func isBilling(_ url: URL) -> Bool {
        isConsole(url) && ["/me/bills", "/me/bills/"].contains(url.path)
    }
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

    static func pageScript(selectMonthly: Bool = false, openMonthly: Bool = true) -> String {
        let selection = selectMonthly ? "true" : "false"
        let opening = selectMonthly && openMonthly ? "true" : "false"
        return #"""
        (() => {
            const result = {authenticated:false, values:[], selectedMonthly:false};
            const done = phase => Object.assign(result, {phase});
            if (location.origin !== 'https://cloud.siliconflow.cn' || location.username || location.password)
                return done('origin');
            const path = location.pathname.replace(/\/$/, '');
            if (!['/me/bills','/me/expensebill'].includes(path)) return done('route');
            const all = (selector, root = document) => [...root.querySelectorAll(selector)];
            const visible = e => e?.getClientRects().length > 0 && getComputedStyle(e).visibility === 'visible';
            const text = e => (e?.innerText || '').replace(/\s+/g, ' ').trim();
            const links = all('a[href]').filter(e => e.origin === location.origin && !e.username && !e.password
                && e.pathname.replace(/\/$/, '') === '/me/bills');
            result.links = links.length;
            // A collapsed sidebar can still contain the authenticated navigation link.
            result.authenticated = links.some(e => visible(e) || e.closest('nav,aside,[role="navigation"],[role="menu"]'));
            if (!result.authenticated) return done('navigation');
            if (path === '/me/expensebill') {
                result.values = all('[role="tab"]').filter(e => visible(e) && /^余额\s*¥/.test(text(e)))
                    .map(e => ({kind:'balance',text:text(e)}));
                return done('sample');
            }
            const months = all('input[placeholder="选择月份"],input[placeholder="请选择月份"],input[aria-label="选择月份"],input[aria-label="请选择月份"],input[type="month"],.ant-picker-month input,.arco-picker-month input')
                .filter(visible);
            const nodes = all('span,div,p,dt,strong,label,button,li').filter(e => e.childElementCount < 4);
            const matching = pattern => {
                const hits = nodes.filter(e => pattern.test(e.textContent.trim()) && visible(e) && pattern.test(text(e)));
                return hits.filter(e => !hits.some(other => e !== other && e.contains(other)));
            };
            const monthly = /^(?:按月|按月汇总|按月统计|按月查看|月账单|月度账单)$/;
            const monthWords = matching(monthly);
            const dayWords = matching(/^(?:按日|按天|按日汇总|按日统计|按日查看|日账单|日度账单)$/);
            const labels = matching(/^账单金额[：:]?$/);
            const filters = matching(/^请选择产品$/);
            const fields = all('input[placeholder="请选择产品"]').filter(visible);
            const candidatesForControl = all('button,label,[role="tab"],[role="radio"],[role="button"],.ant-segmented-item,.arco-radio,.ant-radio-button-wrapper');
            // Custom segmented selectors also use plain spans. Only consider
            // those paired with a day selector in the same immediate group.
            for (const word of monthWords) {
                const group = word.parentElement;
                if (group && dayWords.some(e => group.contains(e))) candidatesForControl.push(word);
            }
            const prohibited = 'a,button[type="submit"],:disabled,[aria-disabled="true"],.ant-select-disabled,.ant-select-item-option-disabled';
            const menuSelector = '.ant-select-dropdown,.arco-select-popup,.el-select-dropdown,.semi-select-option-list,.ant-dropdown';
            const menus = menuSelector + ',[role="listbox"],[role="menu"]';
            const controls = [...new Set(candidatesForControl)].filter(e => visible(e) && monthly.test(text(e))
                && !e.closest(prohibited + ',' + menus) && !e.closest('form button:not([type="button"])')
                && (!dayWords.length || dayWords.some(d => !d.closest(menus) && e.parentElement?.contains(d))));
            const outer = controls.filter(e => !controls.some(other => other !== e && other.contains(e)));
            result.months = months.length;
            result.controls = outer.length;
            result.hidden = document.hidden ? 1 : 0;
            result.inputs = all('input:not([type="hidden"])').filter(visible).length;
            result.tabs = all('[role="tab"],[role="radio"],.ant-segmented-item').filter(visible).length;
            result.frames = all('iframe').filter(visible).length;
            result.monthWords = monthWords.length;
            result.dayWords = dayWords.length;
            result.labels = labels.length;
            result.products = filters.length + fields.length;
            if (all('[aria-busy="true"],[role="progressbar"],.ant-spin-spinning,.arco-spin-loading').some(visible))
                return done('busy');
            const filter = filters[0] || fields[0];
            const select = filter?.closest('.ant-select,.arco-select,[role="combobox"]');
            if (filters.length > 1 || fields.length > 1 || !filter || fields.some(e => e.value.trim())
                || (select && all('.ant-select-selection-item,.arco-select-view-value,[aria-selected="true"]',select).some(visible)))
                return done('product');
            if (labels.length !== 1) return done('label');
            if (months.length !== 1) {
                if (!months.length && \#(selection) && outer.length === 1) {
                    outer[0].click();
                    result.selectedMonthly = true;
                    return done('select');
                }
                if (months.length || outer.length) return done('month');
                // An open dropdown can repeat the selected day label. Bind
                // only the original trigger, never a random popup in the page.
                const days = dayWords.filter(e => !e.closest(menus));
                const day = days.length === 1 ? days[0] : null;
                const trigger = day?.closest('.ant-select,.arco-select,.el-select,.semi-select,.ant-dropdown-trigger')
                    || day?.closest('[role="combobox"],[aria-haspopup="listbox"],[aria-haspopup="menu"],button[aria-controls]');
                const native = all('select').filter(e => visible(e) && !e.closest(prohibited)
                    && e.selectedOptions.length === 1 && /^按[日天]$/.test(e.selectedOptions[0].text.trim()));
                result.native = native.length;
                result.trigger = day?.closest('button,[role="button"],[role="tab"],[role="radio"],label') ? 1 : 0;
                result.daySelect = trigger ? 1 : 0;
                // A navigation sidebar with role="menu" is not an open dropdown.
                result.menus = all(menuSelector + ',[role="listbox"]').filter(visible).length;
                if (!trigger && native.length === 1 && \#(selection)) {
                    const choices = [...native[0].options].filter(e => !e.disabled && e.text.trim() === '按月');
                    if (choices.length === 1 && !native[0].multiple) {
                        native[0].selectedIndex = choices[0].index;
                        native[0].dispatchEvent(new Event('change',{bubbles:true}));
                        result.selectedMonthly = true;
                        return done('select');
                    }
                }
                if (!trigger || native.length || !visible(trigger) || trigger.closest(prohibited)
                    || trigger.contains(filter) || !/^按[日天]$/.test(text(day))) return done('month');
                const refs = [trigger,...all('[aria-controls],[aria-owns],[aria-expanded]',trigger)];
                const expanded = refs.some(e => e.getAttribute('aria-expanded') === 'true');
                result.expanded = expanded ? 1 : 0;
                const ids = refs.flatMap(e => ['aria-controls','aria-owns']
                    .flatMap(name => (e.getAttribute(name) || '').split(/\s+/).filter(Boolean)));
                const linked = ids.map(id => document.getElementById(id)).filter(Boolean)
                    .map(e => e.closest(menuSelector) || (e.matches(menus) ? e : null));
                const panels = [...new Set([...linked,...all(menus,trigger)].filter(visible))];
                result.linked = panels.length;
                if (panels.length === 1) {
                    const choices = all('[role="option"],[role="menuitem"],.ant-select-item-option,.arco-select-option,.el-select-dropdown__item',panels[0])
                        .filter(e => visible(e) && !e.closest(prohibited) && text(e) === '按月');
                    const matches = choices.filter(e => !choices.some(o => o !== e && o.contains(e)));
                    result.options = matches.length;
                    if (matches.length === 1 && \#(selection)) {
                        matches[0].click();
                        result.selectedMonthly = true;
                        return done('select');
                    }
                } else if (!panels.length && !expanded && !result.menus && \#(opening)) {
                    const selector = trigger.querySelector('.ant-select-selector,.ant-select-content');
                    if (selector) selector.dispatchEvent(new MouseEvent('mousedown',{bubbles:true,cancelable:true,button:0}));
                    else if (!trigger.matches('button:not([type="button"])') || !trigger.closest('form')) trigger.click();
                    else return done('menu');
                    result.openedMonthly = true;
                    return done('expand');
                }
                return done('menu');
            }
            const month = (months[0].value || '').trim();
            const parts = /^(20\d{2})[-/](0?[1-9]|1[0-2])$/.exec(month)
                || /^(20\d{2})年\s*(0?[1-9]|1[0-2])月$/.exec(month);
            if (!parts) return done('month');
            const period = parts[1] + '-' + parts[2].padStart(2,'0');
            const label = labels[0];
            const adjacent = e => {
                let next = e?.nextElementSibling;
                if (next && !text(next) && next.matches('svg,i,[aria-hidden="true"],[role="img"]'))
                    next = next.nextElementSibling;
                return next;
            };
            const parent = label.parentElement;
            const candidates = [adjacent(label)];
            if (parent && text(parent) === text(label)) candidates.push(adjacent(parent));
            const amounts = candidates.filter(visible).map(text)
                .filter(t => /^[¥￥]\s*-?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?$/.test(t));
            result.amounts = amounts.length;
            if (amounts.length !== 1) return done('amount');
            result.values = [{kind:'monthly',text:amounts[0],period,unfiltered:true}];
            return done('sample');
        })()
        """#
    }

    static func parse(_ raw: [String:Any], url: URL?) throws -> Self {
        guard let url, isConsole(url),
              raw["authenticated"] as? Bool == true,
              let rows = raw["values"] as? [[String:Any]], rows.count == 1,
              let row = rows.first, let kind = row["kind"] as? String, let text = row["text"] as? String else { throw APIProblem(message: "页面尚未就绪或字段不唯一，保留缓存") }
        let pattern: String; let period: String?
        if kind == "balance", ["/me/expensebill", "/me/expensebill/"].contains(url.path) {
            pattern = #"^余额\s*¥\s*(-?[0-9]+(?:\.[0-9]+)?)(?:…|\.\.\.)?\s*[（(]剩余可透支额度\s*¥\s*[0-9]+(?:\.[0-9]+)?[）)]$"#
            period = nil
        } else if kind == "monthly", isBilling(url), row["unfiltered"] as? Bool == true,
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
