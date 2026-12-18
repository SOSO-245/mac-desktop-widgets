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
    private static let balanceCounters = ["links", "hidden", "tabs", "labels", "amounts", "truncated", "details", "exact",
                                          "targets", "hover", "tooltips", "linked", "tips"]
    private let balance: Bool
    private let counts: [Int]

    init(_ raw: [String:Any] = [:], phase override: Phase? = nil) {
        phase = override ?? Phase(rawValue: raw["phase"] as? String ?? "") ?? .unknown
        balance = raw["balancePage"] as? Bool == true
        counts = (balance ? Self.balanceCounters : Self.counters).map { key in
            min(2, max(0, raw[key] as? Int ?? 0))
        }
    }

    var summary: String {
        return phase.rawValue + " " + zip(balance ? Self.balanceCounters : Self.counters, counts).map { name, value in
            name + "=" + (value == 2 ? "2+" : String(value))
        }.joined(separator: " ")
    }

    var hint: String {
        if balance {
            switch phase {
            case .origin, .route: return "官网未进入余额页"
            case .navigation: return "未找到已登录的账单入口"
            case .busy: return "官网仍在加载余额"
            case .label, .amount: return "未能唯一识别完整余额"
            case .sample: return "余额尚未稳定"
            default: return "官网余额尚未就绪"
            }
        }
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
    static func viewport(retry: Bool) -> CGSize {
        retry ? CGSize(width: 1360, height: 920) : CGSize(width: 960, height: 640)
    }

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
    static func isBalance(_ url: URL) -> Bool {
        isConsole(url) && ["/me/expensebill", "/me/expensebill/"].contains(url.path)
    }
    static func currentBalance(_ raw: [String:Any], url: URL?) throws -> Self {
        let reading = try parse(raw, url: url)
        guard reading.kind == "balance" else { throw APIProblem(message: "未读取到官网余额，保留上次记录") }
        return reading
    }

    // Both engines match the entire balance row. The only capture is the
    // account balance. Credit, top-ups and truncated display values are not balances.
    private static let number = #"(?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]+)?"#
    private static let money = #"(?:[¥￥]|CNY|RMB)\s*"#
    private static let balanceStart = #"(?:账户|当前|可用)?余额\s*[：:]?\s*"#
    private static let balanceEnd = #"\s*(?:[（(]\s*(?:剩余)?可透支额度\s*[：:]?\s*\#(money)\#(number)\s*[）)])?"#
    private static let balancePattern = #"^\#(balanceStart)\#(money)(-?\#(number))\#(balanceEnd)$"#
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

    static func pageScript(selectMonthly: Bool = false, openMonthly: Bool = true,
                           hoverBalance: Bool = false, expectNewTooltip: Bool = false) -> String {
        let selection = selectMonthly ? "true" : "false"
        let opening = selectMonthly && openMonthly ? "true" : "false"
        let hover = hoverBalance ? "true" : "false"
        let expectTooltip = expectNewTooltip ? "true" : "false"
        return #"""
        (() => {
            const result = {authenticated:false, values:[], selectedMonthly:false};
            const done = phase => Object.assign(result, {phase});
            if (location.origin !== 'https://cloud.siliconflow.cn' || location.username || location.password)
                return done('origin');
            const path = location.pathname.replace(/\/$/, '');
            if (!['/me/bills','/me/expensebill'].includes(path)) return done('route');
            result.balancePage = path === '/me/expensebill';
            const all = (selector, root = document) => [...root.querySelectorAll(selector)];
            const visible = e => e?.getClientRects().length > 0 && getComputedStyle(e).visibility === 'visible';
            const text = e => (e?.innerText || '').replace(/\s+/g, ' ').trim();
            const links = all('a[href]').filter(e => e.origin === location.origin && !e.username && !e.password
                && e.pathname.replace(/\/$/, '') === '/me/bills');
            result.links = links.length;
            // A collapsed sidebar can still contain the authenticated navigation link.
            result.authenticated = links.some(e => visible(e) || e.closest('nav,aside,[role="navigation"],[role="menu"]'));
            if (!result.authenticated) return done('navigation');
            if (result.balancePage) {
                if (document.readyState === 'loading') return done('busy');
                const tabs = all('[role="tab"]').filter(visible);
                result.tabs = tabs.length;
                result.hidden = document.hidden ? 1 : 0;
                if (all('[aria-busy="true"],[role="progressbar"],.ant-spin-spinning,.arco-spin-loading,.ant-skeleton').some(visible))
                    return done('busy');
                const headed = /^(?:账户|当前|可用)?余额(?=$|\s|[：:¥￥]|CNY|RMB)/;
                const rows = tabs.filter(e => headed.test(text(e)));
                // Outside tabs, accept only a complete inline row or an
                // exact label whose immediate parent is the complete row.
                const hits = all('span,div,p,dt,strong,label,li,dd,section').filter(e =>
                    e.childElementCount < 6 && headed.test(e.textContent.trim()) && visible(e) && headed.test(text(e))
                    && !e.closest('[role="tab"],nav,aside,table,[role="table"],[role="row"],button,a')
                    && !tabs.some(tab => e.contains(tab)));
                for (const e of hits.filter(e => !hits.some(other => other !== e && e.contains(other)))) {
                    rows.push(/^\#(balanceStart)$/.test(text(e)) && visible(e.parentElement) ? e.parentElement : e);
                }
                result.labels = rows.length;
                if (rows.length !== 1) return done('label');
                const row = rows[0], display = text(row);
                const full = /\#(balancePattern)/;
                const clipped = /^\#(balanceStart)\#(money)(-?\#(number))(?:…|\.\.\.)\#(balanceEnd)$/.exec(display);
                let value = full.exec(display)?.[1];
                result.truncated = clipped ? 1 : 0;
                if (clipped) {
                    // Match the clipped balance inside its own row. Never hover
                    // a tab, credit, link, form control or top-up option.
                    const piece = /^(?:\#(balanceStart))?(?:\#(money))?(-?\#(number))(?:…|\.\.\.)$/;
                    const parts = all('span,div,strong,b,em,p,small,i,output',row).filter(e =>
                        visible(e) && piece.exec(text(e))?.[1] === clipped[1]
                        && !e.closest('a,button,input,select,textarea,[role="button"],[aria-hidden="true"]'));
                    const targets = parts.filter(e => !parts.some(other => e !== other && e.contains(other)));
                    result.targets = targets.length;
                    parts.push(row);
                    const details = parts.flatMap(e => ['title','aria-label'].map(k => e.getAttribute(k)?.trim())).filter(Boolean);
                    result.details = details.length;
                    // Keep no page state. The caller allows an unlinked tip only
                    // after a hover with no visible pre-existing tooltip.
                    const selector = '[role="tooltip"],.ant-tooltip-inner,.arco-tooltip-content,.el-popper.is-dark,.semi-tooltip-content';
                    const popups = all(selector).filter(e => visible(e)
                        && !e.closest('[aria-hidden="true"],.ant-tooltip-hidden,.arco-trigger-popup-hidden'));
                    const tips = popups.filter(e => !popups.some(other => e !== other && e.contains(other)));
                    const ids = parts.flatMap(e => ['aria-describedby','aria-controls'].flatMap(k =>
                        (e.getAttribute(k) || '').split(/\s+/).filter(Boolean)));
                    const linked = tips.filter(e => ids.some(id => {
                        const ref = document.getElementById(id);
                        return ref && (ref === e || (ref.matches(selector) && ref.contains(e)));
                    }));
                    result.tooltips = tips.length;
                    result.linked = linked.length;
                    const usable = linked.length === 1 ? linked
                        : (!linked.length && \#(expectTooltip) && tips.length === 1 ? tips : []);
                    result.tips = usable.length;
                    const complete = [...details, ...usable.map(text)].map(t => full.exec(t)?.[1]
                        || /^(?:\#(balanceStart))?(?:\#(money))?(-?\#(number))$/.exec(t)?.[1]).filter(Boolean);
                    const unique = [...new Set(complete.map(v => v.replace(/,/g,'')))];
                    const prefix = clipped[1].replace(/,/g,'');
                    result.exact = unique.length;
                    if (unique.length === 1 && unique[0].startsWith(prefix)
                        && (prefix.includes('.') || unique[0].startsWith(prefix + '.')) && unique[0].length > prefix.length)
                        value = unique[0];
                    if (!value && \#(hover) && !\#(expectTooltip) && targets.length === 1 && !linked.length) {
                        const target = targets[0], box = target.getBoundingClientRect();
                        const point = {clientX:box.left + box.width/2,clientY:box.top + box.height/2,cancelable:true};
                        target.dispatchEvent(new MouseEvent('mouseover',{...point,bubbles:true}));
                        target.dispatchEvent(new MouseEvent('mouseenter',point));
                        result.hoveredBalance = true;
                        result.hover = 1;
                    }
                }
                result.amounts = value ? 1 : 0;
                if (!value) return done('amount');
                result.values = [{kind:'balance',text:'余额 ¥' + value}];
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
        if kind == "balance", isBalance(url) {
            pattern = balancePattern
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
