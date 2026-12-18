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
        let empty = UserDefaults(suiteName: "local.toolbox.tests." + UUID().uuidString)!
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
            item.desk.toggleLock()
            require(item.panel.locked,"lock "+key.name)
            item.desk.showSettings()
            require(host.section == key.section,"routing "+key.name)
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
            host.section = page
            root.layoutSubtreeIfNeeded()
            spin(0.08)
            if page == .desktop, let folder = ProcessInfo.processInfo.environment["DESK_TEST_CAPTURE"],
               let bitmap = root.bitmapImageRepForCachingDisplay(in:root.bounds) {
                root.cacheDisplay(in:root.bounds,to:bitmap)
                try? bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:folder).appendingPathComponent("desktop-test.png"))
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
