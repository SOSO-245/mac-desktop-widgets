import AppKit
import SwiftUI
import DeskCore
import ToolboxKit

import CardHome
import CardVitals
import CardNikki
import CardFlClash
import CardCodex
import CardCalendar
import CardAPI

@MainActor enum DeskCheck {
    static func require(_ yes: Bool, _ message: String) {
        if !yes { fputs("FAIL " + message + "\n",stderr); exit(1) }
    }
    static func spin(_ seconds: Double) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            autoreleasepool { _ = RunLoop.main.run(mode:.default,before:end) }
        }
    }
    static func migration() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("status"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let encoder = JSONEncoder()
        let now = Date()
        let order = Array(Module.allCases.reversed())
        let draft: [String: Any] = ["order": order.map(\.id), "edge": "right"]
        try JSONSerialization.data(withJSONObject: draft).write(to: folder.appendingPathComponent("draft.json"))
        var grid = GridPreferences()
        grid.snap = true
        grid.automatic = true
        try encoder.encode(grid).write(to: folder.appendingPathComponent("grid.json"))
        let suite = "local.toolbox.tests." + UUID().uuidString
        let empty = UserDefaults(suiteName: suite)!
        defer { empty.removePersistentDomain(forName: suite) }
        empty.set(true, forKey: "pinned")
        for (index,key) in order.enumerated() {
            let state = CardPresence(id: key.id, updated: now, visible: index <= 1, size: "small",
              frame: CardPlacement(CGRect(x: 20 + 180 * index, y: 100, width: 164, height: 164)),
              glass: true, brightness: -14, transparency: 36)
            try encoder.encode(state).write(to: folder.appendingPathComponent("status/" + key.id + ".json"))
        }
        let p = try LegacyDesktop.read(from: folder, now: now, domain: { _ in empty })
        require(p[.api].pinned && p[.api].locked, "API pin migration")
        require(p.enabled == Array(order.prefix(2)) && p.order == order && p.snap && p.autoArrange && p.right, "desktop import")
        require(p[order[1]].origin == CGPoint(x: 200, y: 100) && p.brightness == -14 && p.lightweight, "position and glass")
        let stale = try? LegacyDesktop.read(from: folder, now: now.addingTimeInterval(301), domain: { _ in empty })
        require(stale == nil, "outdated input")
        try Data("{}".utf8).write(to: folder.appendingPathComponent("status/" + order[0].id + ".json"))
        let corrupt = try? LegacyDesktop.read(from: folder, now: now, domain: { _ in empty })
        require(corrupt == nil, "incomplete input")
        print("PASS one-time migration, selection, stale and corrupt input")
    }
    static func placement() {
        let primary = CGRect(x: 0, y: 50, width: 1200, height: 800)
        let left = CGRect(x: -1000, y: 0, width: 1000, height: 900)
        let screens = [primary, left]
        func fit(_ x: Int, _ y: Int) -> CGPoint? {
            ScreenPlacement.fitted(CGRect(x:x, y:y, width:164, height:164), in:screens)?.origin
        }
        require(fit(42, 49) == CGPoint(x:42, y:50), "Dock edge")
        require(fit(1037, 687) == CGPoint(x:1036, y:686), "one point overflow")
        require(fit(-1001, 200) == CGPoint(x:-1000,y:200), "negative display coordinates")
        require(fit(-100, 280) == CGPoint(x:-164, y:280), "biggest intersection wins")
        require(fit(1199, 100) == CGPoint(x:1036,y:100), "last visible point")
        require(fit(1200, 100) == nil, "disconnected screen")
        require(fit(30, 75) == CGPoint(x:30, y:75), "untouched visible frame")
        print("PASS screen placement, edge, Dock, display removal and negative origin")
    }
    static func menuColors() {
        let original = MenuPalette()
        let tones: [(DeskMenuTone, Int?)] = [
            (.normal, 0x66FFAD), (.high, 0xFF6EC2), (.peak, 0xD67AFF),
            (.codex, 0xFF59A3), (.antigravity, 0x2ECCFF), (.power, 0x34C759),
            (.mint, 0x59FFC4), (.neutral, nil), (.separator, nil)
        ]
        for (tone, tint) in tones {
            require(MenuPalette.original(tone) == tint, "original menu tone " + tone.rawValue)
        }
        require(DeskMenuTone.latency(nil) == .neutral && DeskMenuTone.latency(2000) == .normal
                && DeskMenuTone.latency(2001) == .high, "menu latency boundary")
        let reset = DeskCard()
        let primary = "Codex · 123:45:56 待确认"
        let other = "反重力 · 123:45:56 待确认"
        reset.setMenuRuns { [DeskMenuRun(primary, .codex), DeskMenuRun(" · ", .separator),
                             DeskMenuRun(other, .antigravity)] }
        let dual = MenuSummary.read(.codex, card: reset)
        let api = DeskCard()
        api.status = { "API" }
        let items = [MenuSummary(key: .calendar, runs: [DeskMenuRun("")]), dual,
                     MenuSummary(key: .home, runs: [DeskMenuRun("3500 W", .peak)]),
                     MenuSummary.read(.api, card: api),
                     MenuSummary(key: .nikki, runs: [DeskMenuRun("125 ms", .normal)]),
                     MenuSummary(key: .vpn, runs: [DeskMenuRun("2200 ms", .high)])]
        let line = MenuLine(items, palette: original)
        let text = primary + " · " + other
        require(reset.status() == text && line.parts.map(\.text).joined() == " " + text + "  ·  3500 W  ·  API +2",
                "two complete countdowns, three visible summaries and overflow")
        require(line.parts.compactMap(\.color) == [0xFF59A3, 0x2ECCFF, 0xD67AFF, 0x59FFC4]
                && line.icon == 0xFF59A3, "separate tones and first reset icon")
        let renderer = MenuRenderer()
        let button = NSButton()
        require(renderer.apply(line, to: button) && !renderer.apply(line, to: button), "skip duplicate menu redraw")
        let title = button.attributedTitle.string
        var palette = original
        palette.values[MenuPalette.toneKey(.codex, .codex)] = 0x1299DA
        let tinted = MenuLine(items, palette: palette)
        require(renderer.apply(tinted, to: button) && button.attributedTitle.string == title && tinted.icon == 0x1299DA,
                "menu color-only update")
        let ink = button.attributedTitle.attribute(.foregroundColor, at: 1, effectiveRange: nil) as? NSColor
        require(ink.flatMap(MenuPalette.rgb) == 0x1299DA, "rendered menu color")
        palette.values[Module.codex.rawValue] = 0x004466
        palette.values[MenuPalette.icon] = 0xFF9933
        let fixed = MenuLine([dual], palette: palette)
        require(fixed.parts.map(\.color) == [nil, 0x004466, nil, 0x004466] && fixed.icon == 0xFF9933,
                "summary overrides tones but not separator or explicit icon")
        palette.values[Module.codex.rawValue] = MenuPalette.system
        palette.values[MenuPalette.icon] = MenuPalette.system
        let system = MenuLine([dual], palette: palette)
        require(system.icon == nil && system.parts.allSatisfy { $0.color == nil } && renderer.apply(system, to: button),
                "restore system colors")
        require(renderer.apply(line, to: button) && renderer.last == line, "restore original colors")

        let first = "OpenAI ¥1,234,567.89"
        let second = "Gemini JP¥123,456,789.01"
        let third = "硅基流动 ¥987,654.32"
        api.setMenuRuns { [DeskMenuRun(first, .mint)] }
        let single = MenuLine([MenuSummary.read(.api, card: api)], palette: original)
        require(single.parts.last?.text == first, "single API amount retains decimals")
        api.setMenuRuns { [DeskMenuRun(first, .mint), DeskMenuRun(" · ", .separator),
                           DeskMenuRun(second, .mint), DeskMenuRun(" · ", .separator), DeskMenuRun(third, .mint)] }
        let fullAPI = [first, second, third].joined(separator: " · ")
        var apiPalette = original
        apiPalette.select(Module.api.rawValue, 0xABCDEF)
        let metrics = MenuSummary.read(.api, card: api)
        let multi = MenuLine([metrics, items[2], items[4], items[5]], palette: apiPalette)
        require(api.status() == fullAPI && multi.parts.map(\.text).joined() == " " + fullAPI + "  ·  3500 W  ·  125 ms +1",
                "all API metrics share a single card slot with no partial amounts")
        require(multi.parts.prefix(6).map(\.color) == [nil, 0xABCDEF, nil, 0xABCDEF, nil, 0xABCDEF],
                "API separators retain system color")
        require(renderer.apply(multi, to: button) && button.toolTip?.contains(fullAPI) == true
                && !renderer.apply(multi, to: button), "complete API tooltip and duplicate suppression")
        let overflow = MenuLine([dual, items[2], items[4], metrics], palette: original)
        require(renderer.apply(overflow, to: button) && button.toolTip?.contains(fullAPI) == true
                && !button.attributedTitle.string.contains(first), "overflow API remains available in tooltip")
        require(renderer.apply(system, to: button) && button.toolTip?.contains(first) == false, "clear API tooltip")

        var remembered = MenuPalette()
        remembered.select(MenuPalette.icon, 0x123456)
        remembered.select(MenuPalette.icon, MenuPalette.system)
        require(remembered.values[MenuPalette.icon + ".custom"] == 0x123456, "remember custom swatch")
        let suite = "local.toolbox.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let colors = MenuColors(defaults: defaults)
        var updates = 0
        colors.changed = { updates += 1 }
        colors.replace(palette)
        colors.replace(palette)
        let deferred = defaults.object(forKey: MenuPalette.storage) == nil
        colors.flush()
        let reloaded = MenuColors(defaults: UserDefaults(suiteName: suite)!)
        let restored = reloaded.palette == palette
        reloaded.replace(original)
        reloaded.flush()
        require(updates == 1 && deferred && restored, "menu persistence and duplicate suppression")
        require(defaults.object(forKey: MenuPalette.storage) == nil && MenuPalette(defaults: defaults) == original,
                "remove stored overrides on reset")
        print("PASS menu colors, segmentation, latency, overflow, rendering and isolated preferences")
    }
    static func run() {
        placement()
        do { try migration() } catch { require(false, "migration error") }
        let host = DeskManager(preview:true,hidden:true)
        host.restore()
        require(host.live.isEmpty && host.prefs.lightweight, "cold launch must not start services")
        let names = Set(Module.allCases.map(\.id))
        require(names == Set(ToolModule.all.map(\.id)), "catalog")
        require(Set(Module.allCases.map { ObjectIdentifier(DeskPreferences.store($0.id)) }).count == 7,"isolated defaults")
        require(CardHome.usesCardDefaults(DeskPreferences.store(Module.home.id)), "Home defaults binding")
        require(CardVitals.usesCardDefaults(DeskPreferences.store(Module.vitals.id)), "Vitals defaults binding")
        require(CardNikki.usesCardDefaults(DeskPreferences.store(Module.nikki.id)), "Nikki defaults binding")
        require(CardFlClash.usesCardDefaults(DeskPreferences.store(Module.vpn.id)), "FlClash defaults binding")
        require(CardCodex.usesCardDefaults(DeskPreferences.store(Module.codex.id)), "Codex defaults binding")
        require(CardCalendar.usesCardDefaults(DeskPreferences.store(Module.calendar.id)), "Calendar defaults binding")
        require(CardAPI.usesCardDefaults(DeskPreferences.store(Module.api.id)), "API defaults binding")
        require(Module.allCases.allSatisfy { DeskPreferences.store($0.id) !== UserDefaults.standard }, "host defaults unaffected")
        print("PASS seven scoped defaults and independent host")
        let bench = ProcessInfo.processInfo.environment["DESK_CHECK_SET"]
        if let bench {
            let requested = Set(bench.split(separator:",").map(String.init))
            let list = Module.allCases.filter { requested.contains($0.rawValue) || bench == "all" }
            for key in list { host.enable(key,true) }
            require(host.live.count == list.count,"selected")
            for item in host.live.values {
                item.panel.contentView?.layoutSubtreeIfNeeded()
                item.panel.contentView?.displayIfNeeded()
                if let v = item.panel.contentView, let b = v.bitmapImageRepForCachingDisplay(in:v.bounds) {
                    v.cacheDisplay(in:v.bounds, to:b)
                }
            }
            spin(2)
            print("READY \(getpid()) \(list.count)")
            fflush(stdout)
            spin(min(90,Double(ProcessInfo.processInfo.environment["DESK_CHECK_SECONDS"] ?? "12") ?? 12))
            require(host.saveCount == 0, "idle write")
            host.stop()
            print("PASS isolated idle")
            return
        }
        menuColors()
        let contexts = autoreleasepool { () -> [WeakContext] in
            exercise(host, names: names)
        }
        spin(1)
        let held = contexts.compactMap { $0.value?.id }
        require(held.isEmpty, "contexts retained after close: \(held)")
        print("PASS released all card contexts")
        host.stop()
        print("PASS 7 modules, 21 sizes, settings navigation, layout, selection and clean shutdown")
    }
    static func exercise(_ host: DeskManager, names: Set<String>) -> [WeakContext] {
        host.enable(.vitals,true)
        host.enable(.calendar,true)
        require(Set(host.live.keys) == Set([.vitals,.calendar]),"independent startup")
        let saved = try! PropertyListEncoder().encode(host.prefs)
        let relaunched = DeskManager(preview:true, hidden:true,
            fixture:try! PropertyListDecoder().decode(Preferences.self,from:saved))
        relaunched.restore()
        require(Set(relaunched.live.keys) == Set([.calendar,.vitals]), "relaunch started an unselected card")
        relaunched.stop()
        host.live.values.forEach { $0.recordFrame() }
        let first = WeakContext(host.live[.vitals]!.desk)
        if let card = host.live[.vitals] {
            let menu = card.quickMenu()
            for action in ["small","pin","close"] {
                guard let item = menu.items.first(where: { $0.representedObject as? String == action }) else { exit(3) }
                card.performQuickAction(item)
            }
            require(host.prefs[.vitals].pinned && host.prefs[.vitals].size == "small", "quick menu")
        }
        require(host.live[.vitals] == nil && host.live.count == 1, "release after deselection")
        host.enable(.calendar,false)
        print("PASS selective launch and release")
        for key in Module.allCases {
            host.enable(key,true)
            guard let item = host.live[key] else { exit(2) }
            let identity = ObjectIdentifier(item)
            host.enable(key,true)
            require(ObjectIdentifier(host.live[key]!) == identity, "duplicate initialization")
            for size in ["small","large","medium"] {
                host.edit(key) { $0.size = size }
                item.panel.contentView?.layoutSubtreeIfNeeded()
                require(item.panel.frame.size == item.dimensions(size), "dimensions "+key.name+" "+size)
            }
            item.visibility(true)
            item.visibility(false)
            _ = item.card.status()
            require(!item.quickMenu().items.contains { $0.representedObject as? String == "lock" }, "no card lock "+key.name)
            for lock in [true, false, true] {
                host.edit(key) { $0.locked = lock }
                require(item.panel.locked == lock && host.prefs[key].locked == lock, "central lock "+key.name)
            }
            item.desk.showSettings()
            require(host.section == key.section && host.focus == key,"routing "+key.name)
            if key == .api {
                host.edit(key) { $0.inBar = true }
                var callbacks = 0
                host.onMenuChange = { callbacks += 1 }
                item.desk.menuChanged()
                require(callbacks == 1, "API settings refresh menu immediately")
                host.edit(key) { $0.inBar = false }
                item.desk.menuChanged()
                require(callbacks == 2, "disabled API menu does not refresh on settings changes")
                host.onMenuChange = {}
            }
            print("PASS "+key.name)
        }
        require(Set(DeskSignals.shared.frames.keys) == names, "seven in-process frames")
        if let directory = ProcessInfo.processInfo.environment["DESK_TEST_CAPTURE"] {
            for (key,item) in host.live {
                guard let view = item.panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in:view.bounds) else { continue }
                view.cacheDisplay(in:view.bounds, to:rep)
                let url = URL(fileURLWithPath: directory).appendingPathComponent(key.rawValue + ".png")
                try? rep.representation(using:.png,properties:[:])?.write(to:url)
            }
        }
        let data = try! PropertyListEncoder().encode(host.prefs)
        let roundtrip = try! PropertyListDecoder().decode(Preferences.self,from:data)
        require(roundtrip == host.prefs,"preferences round trip")
        host.change { $0.lightweight = false }
        host.change { $0.lightweight = true }
        let layout = Array(host.arrangement().values)
        for (i,r) in layout.enumerated() {
            require(host.area.contains(r) && !layout.dropFirst(i+1).contains(where: { r.intersects($0) }),"layout overlap")
        }
        if layout.count == 7 {
            host.arrange()
            host.undoLayout()
            require(host.undo.isEmpty,"undo")
        }
        let root = NSHostingView(rootView:ControlCenter(host:host))
        root.sizingOptions = []
        root.frame = CGRect(x:0,y:0,width:1120,height:800)
        let window = NSWindow(contentRect:root.frame,styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.contentView = root
        for page in SectionID.allCases {
            if page == .menu {
                host.edit(.home) { $0.inBar = true }
                host.edit(.codex) { $0.inBar = true }
                require(host.menuSummaries().map(\.key) == [.home, .codex], "menu selection and order")
            }
            host.section = page
            root.layoutSubtreeIfNeeded()
            spin(0.08)
            if (page == .desktop || page == .menu), let folder = ProcessInfo.processInfo.environment["DESK_TEST_CAPTURE"],
               let bitmap = root.bitmapImageRepForCachingDisplay(in:root.bounds) {
                root.cacheDisplay(in:root.bounds,to:bitmap)
                let file = page == .menu ? "menu-test.png" : "desktop-test.png"
                try? bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder).appendingPathComponent(file))
            }
            if page == .desktop, let folder = ProcessInfo.processInfo.environment["DESK_TEST_CAPTURE"] {
                let original = root.frame.size
                for width in [820, 1040, 1140, 1260, 1440] {
                    window.setContentSize(NSSize(width: width, height: width == 820 ? 540 : 820))
                    root.layoutSubtreeIfNeeded()
                    spin(0.1)
                    guard let bitmap = root.bitmapImageRepForCachingDisplay(in:root.bounds) else { exit(4) }
                    root.cacheDisplay(in:root.bounds,to:bitmap)
                    try? bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder).appendingPathComponent("desktop-\(width).png"))
                }
                window.setContentSize(original)
            }
            if page == .menu {
                host.edit(.home) { $0.inBar = false }
                host.edit(.codex) { $0.inBar = false }
                require(host.menuSummaries().isEmpty, "menu deselection")
            }
        }
        window.contentView = nil
        window.close()
        let contexts = [first] + host.live.values.map { WeakContext($0.desk) }
        for key in Module.allCases { host.enable(key,false) }
        spin(0.4)
        require(host.live.isEmpty && DeskSignals.shared.frames.isEmpty && DeskSignals.shared.water.isEmpty,"disabled cleanup")
        require(host.saveCount == 0,"preview wrote settings")
        return contexts
    }
    final class WeakContext {
        weak var value: DeskContext?
        init(_ value: DeskContext) { self.value = value }
    }
}
