import Foundation
import JavaScriptCore
@main struct SiliconTests {
 static func main() throws {
  var count = 0
  func check(_ value: Bool) { precondition(value); count += 1 }
  check(SiliconBillCheck.viewport(retry: false) == CGSize(width: 960, height: 640))
  check(SiliconBillCheck.viewport(retry: true) == CGSize(width: 1360, height: 920))
  let wallet = URL(string:"https://cloud.siliconflow.cn/me/expensebill")!
  let bills = URL(string:"https://cloud.siliconflow.cn/me/bills")!
  let balance:[String:Any] = ["kind":"balance","text":"余额 ¥123.4567 （剩余可透支额度 ¥ 0）"]
  let monthly:[String:Any] = ["kind":"monthly","text":"¥ 4.25","period":"2026-10","unfiltered":true]
  func raw(_ rows:[[String:Any]], auth:Bool = true) -> [String:Any] { ["authenticated":auth,"values":rows] }
  func rejected(_ value:[String:Any],_ url:URL?) { check((try? SiliconPageReading.parse(value,url:url)) == nil) }
  let a = try SiliconPageReading.parse(raw([balance]),url:wallet)
  check(a.value.amount == Decimal(string:"123.4567") && a.period == nil)
  check(SiliconPageReading.isBalance(wallet) && !SiliconPageReading.isBalance(bills))
  for text in ["余额￥-1,234.56", "账户余额：CNY -1,234.56", "可用余额 RMB -1234.56 （可透支额度￥9,876.53）"] {
      let entry = try SiliconPageReading.currentBalance(raw([["kind":"balance","text":text]]), url:wallet)
      check(entry.value.amount == Decimal(string:"-1234.56") && entry.value.currency == "CNY")
  }
  for text in ["余额 ¥123.4567… （剩余可透支额度 ¥ 0）","余额 ￥12...","余额 4.25","余额 $ 4.25","余额 ¥1 ¥2",
               "剩余可透支额度 ¥3","余额 ¥ 2.00 充值 ¥100","充值余额 ¥2","余额 ￥12,34.56","余额 ¥0.09（剩余可透支额度 $2）"] {
      rejected(raw([["kind":"balance","text":text]]),wallet)
  }
  check((try? SiliconPageReading.currentBalance(raw([monthly]),url:bills)) == nil)
  let b = try SiliconPageReading.parse(raw([monthly]),url:bills)
  check(b.value.amount == Decimal(string:"4.25") && b.period == "2026-10")
  let beforeRollover = ISO8601DateFormatter().date(from: "2026-10-31T15:59:59Z")!
  let rollover = beforeRollover.addingTimeInterval(1)
  check(SiliconPageReading.currentMonth(at: beforeRollover) == "2026-10")
  check(SiliconPageReading.currentMonth(at: rollover) == "2026-11")
  let october = try SiliconPageReading.currentBill(raw([monthly]),url:bills,at:beforeRollover)
  check(october.value == b.value)
  check((try? SiliconPageReading.currentBill(raw([monthly]),url:bills,at:rollover)) == nil)
  var november = monthly; november["period"] = "2026-11"; november["text"] = "¥ 0.00"
  let zeroBill = try SiliconPageReading.currentBill(raw([november]),url:bills,at:rollover)
  check(zeroBill.value.amount == 0 && zeroBill.period == "2026-11")
  november["text"] = "￥1,234.56"
  let groupedBill = try SiliconPageReading.currentBill(raw([november]),url:bills,at:rollover)
  check(groupedBill.value.amount == Decimal(string:"1234.56"))
  check((try? SiliconPageReading.currentBill(raw([balance]),url:wallet,at:rollover)) == nil)
  rejected(raw([balance,balance]),wallet)
  rejected(raw([]),wallet)
  rejected(raw([balance],auth:false),wallet)
  rejected(raw([monthly]),wallet)
  rejected(raw([balance]),URL(string:"https://cloud.siliconflow.cn.attacker.example/me/expensebill"))
  rejected(raw([balance]),URL(string:"http://cloud.siliconflow.cn/me/expensebill"))
  for text in ["¥ 4.25 $ 2.00","账单金额 ¥4.25","¥ 4.25 trailing","$ 4.25","¥ 4.25 ¥0.00","¥ 12,34.56"] {
   var bad = monthly; bad["text"] = text; rejected(raw([bad]),bills)
  }
  var filtered = monthly; filtered["unfiltered"] = false; rejected(raw([filtered]),bills)
  var daily = monthly; daily["period"] = "2026-10-30"; rejected(raw([daily]),bills)
  var invalidMonth = monthly; invalidMonth["period"] = "2026-13"; rejected(raw([invalidMonth]),bills)
  var snapshot = Snapshot(); snapshot.siliconBalance = Record(value:a.value,date:Date(timeIntervalSince1970:1234),period:nil)
  snapshot.siliconMonthly = Record(value:b.value,date:Date(timeIntervalSince1970:1235),period:b.period)
  let data = try JSONEncoder().encode(snapshot), decoded = try JSONDecoder().decode(Snapshot.self,from:data)
  check(decoded.siliconBalance?.value == a.value && decoded.siliconMonthly?.period == b.period)
  check(!String(data:data,encoding:.utf8)!.contains("session"))
  let old = try JSONDecoder().decode(Snapshot.self,from:Data("{}".utf8))
  check(old.siliconBalance == nil && old.siliconMonthly == nil)
  snapshot.recordSilicon(zeroBill, at: rollover)
  snapshot.recordSilicon(october, at: rollover)
  let roundTrip = try JSONDecoder().decode(Snapshot.self, from: JSONEncoder().encode(snapshot))
  check(roundTrip.siliconMonthly?.period == "2026-11" && roundTrip.siliconMonthly?.value.amount == 0)
  check(roundTrip.siliconOtherMonth?.period == "2026-10" && roundTrip.siliconOtherMonth?.value.amount == Decimal(string:"4.25"))
  check(old.siliconOtherMonth == nil)
  rejected(raw([monthly]), URL(string:"https://cloud.siliconflow.cn:444/me/bills"))
  rejected(raw([monthly]), URL(string:"https://user@cloud.siliconflow.cn/me/bills"))
  var progress = SiliconBillCheck()
  check(!progress.reenterIfHome(URL(string:"https://example.org/")!))
  check(progress.reenterIfHome(URL(string:"https://cloud.siliconflow.cn/")!))
  check(!progress.reenterIfHome(URL(string:"https://cloud.siliconflow.cn/me")!))
  var openings: [Int] = []
  for tick in 0..<24 where progress.mayOpen(at: tick) {
      progress.opened(at: tick)
      openings.append(tick)
  }
  check(openings == [0, 4])
  var clicks: [Int] = []
  for tick in 0..<24 where progress.maySelect(at: tick) {
      progress.selected(at: tick)
      clicks.append(tick)
  }
  check(clicks == [0, 3, 6])
  check(!progress.confirms(zeroBill))
  check(!progress.confirms(nil))
  check(!progress.confirms(zeroBill))
  check(!progress.confirms(groupedBill))
  check(progress.confirms(groupedBill))
  let privateDiagnostic = SiliconBillProbe(["phase":"arbitrary-page-text","links":3210,"controls":-22,"months":1,"products":"private","amounts":0])
  check(privateDiagnostic.summary == "unknown links=2+ controls=0 months=1 products=0 labels=0 amounts=0 hidden=0 inputs=0 tabs=0 monthWords=0 dayWords=0 frames=0 daySelect=0 expanded=0 linked=0 menus=0 options=0 native=0 trigger=0")

  // Execute the actual JS against an in-memory DOM. No WebKit navigation,
  // external scripts, page contents, persistent storage or user credentials.
  let js = JSContext()!
  js.evaluateScript(#"""
    const getComputedStyle = () => ({visibility:'visible'});
    class MouseEvent { constructor(type, options) {this.type = type; this.button = options.button} }
    let location, document, clicked, hovered;
    function fixture(opts) {
      clicked = 0;
      hovered = 0;
      location = {origin: opts.foreign ? 'https://example.org' : 'https://cloud.siliconflow.cn',
                  pathname: opts.path || '/me/bills'};
      const node = (text, hidden=false) => ({
        innerText:text, textContent:text, childElementCount:0,
        getClientRects(){return hidden ? [] : [1]},
        closest(){return null}, contains(){return false}, matches(){return false},
        click(){clicked++}
      });
      const nav = Object.assign(node('账单',opts.folded),{origin:location.origin, pathname:'/me/bills'});
      if (opts.folded) nav.closest = () => ({});
      const label = node('账单金额');
      label.childElementCount = opts.icon ? 1 : 0;
      const amount = node('￥ 0.00');
      const icon = Object.assign(node(''), {matches(){return true},nextElementSibling:amount});
      label.nextElementSibling = opts.icon ? icon : amount;
      const nodes = [label, amount];
      const wallet = node(opts.row || '余额 ¥ 12.34 （剩余可透支额度 ￥ 9527.70）');
      const tip = node(opts.tip || '12.3456'), extra = node('12.34567'), price = node('￥12.3…');
      price.getBoundingClientRect = () => ({left:0,top:0,width:18,height:12});
      price.dispatchEvent = e => {if (e.type==='mouseover' || e.type==='mouseenter') hovered++; else clicked++};
      price.getAttribute = k => opts.linked && k === 'aria-describedby' ? 'balance-help' : null;
      wallet.querySelectorAll = () => opts.price ? [price,node('￥200')] : [];
      wallet.getAttribute = name => name === 'title' ? opts.title : name === 'aria-label' ? opts.aria : null;
      if (!opts.split) {
        const tabs = node(wallet.innerText + ' 充值');
        tabs.contains = e => e === wallet;
        nodes.push(tabs);
      }
      if (opts.split) {
        const key = node('账户余额');
        key.parentElement = node('账户余额 ￥ 12.34');
        nodes.push(key);
      }
      const panel = node('选项'), list = node('');
      if (opts.dropdown) {
        const dropdown = node('按日'), day = node('按日'), choice = node('按月');
        nodes.push(day);
        day.closest = s => s.startsWith('.ant-select,') ? dropdown : null;
        dropdown.getAttribute = name => name==='aria-expanded' ? (opts.open?'true':'false') : name==='aria-controls' ? 'bill-period' : null;
        dropdown.querySelectorAll = () => [];
        dropdown.querySelector = () => ({dispatchEvent(e){ if (e.type==='mousedown' && e.button===0) clicked++ }});
        list.closest = () => panel;
        panel.querySelectorAll = () => opts.double ? [choice,node('按月')] : [choice];
        if (opts.open) {
          const optionDay = node('按日');
          optionDay.closest = choice.closest = s => s.includes('.ant-select-dropdown') ? panel : null;
          nodes.push(optionDay, choice);
        }
      }
      if (opts.custom) {
        const monthTab = node('按月'), dayTab = node('按日');
        monthTab.parentElement = {contains(e){return !opts.unpaired && e === dayTab}};
        nodes.push(monthTab, dayTab);
      }
      if (!opts.filtered) nodes.push(node('请选择产品'));
      if (opts.duplicate) nodes.push(node('账单金额'));
      const month = Object.assign(node(''), {value:opts.period || '2026-11'});
      document = {getElementById(id){return id==='balance-help' && opts.linked ? tip : id==='bill-period' && opts.open && !opts.unrelated ? list : null},querySelectorAll(s) {
        if (s.startsWith('[role="tooltip"]')) return opts.tip ? (opts.two ? [tip,extra] : [tip]) : [];
        if (s.startsWith('.ant-select-dropdown,')) return opts.open ? [panel] : [];
        if (s === 'a[href]') return opts.loggedOut ? [] : [nav];
        if (s === '[role="tab"]') return opts.split ? [] : [wallet,node('充值 ¥200.00'),node('余额 ￥7.89',true),...(opts.duplicate?[node('余额 ￥7.89')]:[])];
        if (s.startsWith('input[placeholder="选择月份"')) return opts.noPicker ? [] : [month];
        if (s.startsWith('button,label,')) return opts.custom || opts.dropdown ? [] : [node('按月')];
        if (s.startsWith('[aria-busy=')) return opts.busy ? [node('')] : [];
        if (s.startsWith('span,div,')) return nodes;
        return [];
      }};
    }
    """#)
  func page(_ options: String = "{}", select: Bool = true, hover: Bool = false, expectTip: Bool = false) -> [String:Any] {
      let result = js.evaluateScript("fixture(" + options + ");" + SiliconPageReading.pageScript(selectMonthly: select,
          hoverBalance: hover, expectNewTooltip: expectTip))
      precondition(js.exception == nil)
      return result!.toDictionary() as! [String:Any]
  }
  let normalized = try SiliconPageReading.currentBill(page("{path:'/me/bills/',icon:true,folded:true,period:'2026年11月'}"),
      url:URL(string:"https://cloud.siliconflow.cn/me/bills/"), at:rollover)
  check(normalized.value.amount == 0)
  let clipped = "{path:'/me/expensebill',row:'余额 ￥12.3…（剩余可透支额度 ¥200）',price:true,"
  let manual = page(clipped + "}")
  check(manual["hoveredBalance"] == nil && js.evaluateScript("hovered")?.toInt32() == 0)
  let waiting = page(clipped + "}",hover:true)
  check(waiting["hoveredBalance"] as? Bool == true && js.evaluateScript("hovered")?.toInt32() == 2)
  check(SiliconBillProbe(waiting).summary.contains("targets=1 hover=1 tooltips=0 linked=0 tips=0"))
  rejected(waiting,wallet)
  for (args, fresh) in [("tip:'¥12.3456'",true), ("tip:'余额 12.3456',linked:true,two:true",false)] {
      let shown = page(clipped + args + "}",expectTip:fresh)
      let amount = try SiliconPageReading.currentBalance(shown,url:wallet)
      check(amount.value.amount == Decimal(string:"12.3456"))
      check(!SiliconBillProbe(shown).summary.contains("12.3456"))
      check(js.evaluateScript("hovered+clicked")?.toInt32() == 0)
  }
  for (args, fresh) in [("tip:'12.3456'",false), ("tip:'12.3456',two:true",true), ("tip:'12.3456…'",true),
                        ("tip:'¥12.3'",true),("tip:'12.3456 充值 ¥200'",true),("tip:'12.45'",true),
                        ("tip:'赠金 ¥12.3456'",true),("tip:'可透支额度 ¥12.3456'",true)] {
      let shown = page(clipped + args + "}",expectTip:fresh)
      check(js.evaluateScript("hovered+clicked")?.toInt32() == 0)
      rejected(shown,wallet)
  }
  for extra in ["", "row:'余额￥12.34'", "split:true", "row:'余额 ¥12.3… （剩余可透支额度￥200）',title:'12.34'",
                "row:'余额 ￥12.3...',aria:'余额 ￥12.34'"] {
      let rawPage = page("{path:'/me/expensebill/'," + extra + "}")
      let entry = try SiliconPageReading.currentBalance(rawPage, url:wallet)
      check(entry.value.amount == Decimal(string:"12.34"))
      check(SiliconBillProbe(rawPage).phase == .sample && js.evaluateScript("clicked")?.toInt32() == 0)
      check(!SiliconBillProbe(rawPage).summary.contains("12.34"))
  }
  for (extra, phase) in [("row:'充值￥12.34'",SiliconBillProbe.Phase.label),("row:'余额 ¥12.3…'",.amount),
      ("row:'余额 ¥12.3…',title:'12.3'",.amount), ("row:'余额 ¥12.3…',title:'12.44'",.amount),
      ("row:'余额 ¥12.3…',title:'12.34',aria:'12.35'",.amount), ("row:'余额 ￥12.3 充值 ￥45'",.amount),
      ("duplicate:true",.label), ("loggedOut:true",.navigation), ("foreign:true",.origin), ("busy:true",.busy)] {
      let bad = page("{path:'/me/expensebill'," + extra + "}")
      check(SiliconBillProbe(bad).phase == phase && js.evaluateScript("clicked")?.toInt32() == 0)
      rejected(bad,wallet)
  }
  check(SiliconBillProbe(page("{noPicker:true}")).phase == .select && js.evaluateScript("clicked")?.toInt32() == 1)
  check(SiliconBillProbe(page("{noPicker:true}",select:false)).phase == .month)
  let custom = page("{noPicker:true,custom:true}")
  check(SiliconBillProbe(custom).phase == .select && js.evaluateScript("clicked")?.toInt32() == 1)
  check(SiliconBillProbe(custom).summary.contains("monthWords=1 dayWords=1"))
  check(SiliconBillProbe(page("{noPicker:true,custom:true,unpaired:true}")).phase == .month)
  let closed = page("{noPicker:true,dropdown:true}")
  check(SiliconBillProbe(closed).phase == .expand && js.evaluateScript("clicked")?.toInt32() == 1)
  check(closed["openedMonthly"] as? Bool == true && closed["selectedMonthly"] as? Bool == false)
  let opened = page("{noPicker:true,dropdown:true,open:true}")
  check(SiliconBillProbe(opened).phase == .select && js.evaluateScript("clicked")?.toInt32() == 1)
  check(SiliconBillProbe(opened).summary.contains("daySelect=1 expanded=1 linked=1 menus=1 options=1"))
  for (extras, phase) in [("open:true,unrelated:true",SiliconBillProbe.Phase.menu),("open:true,double:true",.menu),
                          ("filtered:true",.product),("duplicate:true",.label),("busy:true",.busy),
                          ("foreign:true",.origin),("path:'/'",.route),("loggedOut:true",.navigation)] {
      let result = page("{noPicker:true,dropdown:true," + extras + "}")
      check(SiliconBillProbe(result).phase == phase && js.evaluateScript("clicked")?.toInt32() == 0)
  }
  for show in ["true","false"] {
      let readOnly = page("{noPicker:true,dropdown:true,open:" + show + "}", select:false)
      check(SiliconBillProbe(readOnly).phase == .menu && js.evaluateScript("clicked")?.toInt32() == 0)
  }
  for (options,phase) in [("{foreign:true}",SiliconBillProbe.Phase.origin),("{busy:true}",.busy),("{filtered:true}",.product),
      ("{duplicate:true}",.label),("{loggedOut:true}",.navigation),("{path:'/'}",.route)] {
      let result = page(options)
      check(SiliconBillProbe(result).phase == phase)
      rejected(result, bills)
  }
  print("PASS \(count) SiliconFlow cache and ambiguity checks")
 }
}
