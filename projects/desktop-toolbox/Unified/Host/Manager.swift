import AppKit
import SwiftUI
import DeskCore
import ToolboxKit

@MainActor final class DeskManager: ObservableObject {
    @Published private(set) var prefs: Preferences
    @Published var section = SectionID.desktop
    @Published var focus = Module.home
    @Published var message = ""
    @Published var display = 0
    @Published private(set) var undo: [Module: CGPoint] = [:]
    private(set) var live = [Module: RunningCard]()
    private(set) var saveCount = 0
    let preview: Bool
    let hidden: Bool
    let defaults: UserDefaults
    let menuColors: MenuColors
    var open: () -> Void = {}
    var onMenuChange: () -> Void = {}
    private var lastSaved: Preferences
    private var pending = Set<Module>()
    private var draft: DispatchWorkItem?
    private var terminating = false
    private var screenChange: DispatchWorkItem?
    private var screens: [CGRect] { NSScreen.screens.map(\.visibleFrame).filter { !$0.isEmpty } }

    init(preview: Bool, hidden: Bool, fixture: Preferences? = nil) {
        self.preview = preview
        self.hidden = hidden
        defaults = DeskPreferences.store("layout")
        menuColors = MenuColors(defaults: preview ? nil : defaults)
        let saved = preview ? (fixture ?? Preferences()) : Preferences.load(from: defaults)
        prefs = saved
        lastSaved = saved
    }
    var area: CGRect {
        let screens = NSScreen.screens
        let chosen = screens.indices.contains(display) ? screens[display] : NSScreen.main
        return (chosen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 880)).insetBy(dx: 20, dy: 20)
    }
    func restore() {
        for key in prefs.enabled { launch(key) }
        onMenuChange()
    }
    private func save() {
        guard prefs != lastSaved, !preview,
              let data = try? PropertyListEncoder().encode(prefs) else { return }
        defaults.set(data, forKey: Preferences.storage)
        lastSaved = prefs
        saveCount += 1
    }
    func enable(_ key: Module, _ on: Bool) {
        guard !terminating, prefs[key].enabled != on else { return }
        prefs[key].enabled = on
        if on {
            launch(key)
        } else {
            pending.remove(key)
            live.removeValue(forKey: key)?.stop()
        }
        if prefs.autoArrange { arrange() }
        save()
        onMenuChange()
    }
    private func launch(_ key: Module) {
        guard live[key] == nil && !terminating else { return }
        prefs[key].initialized = true
        let item = RunningCard(key, prefs: prefs, preview: preview)
        live[key] = item
        item.desk.present = { [weak self] in self?.showOptions(key) }
        item.desk.lockChanged = { [weak self, weak item] in
            if let item { self?.edit(key) { $0.locked = item.desk.locked } }
        }
        item.desk.requestSize = { [weak self] size in
            guard ["small","medium","large"].contains(size) else { return }
            self?.edit(key) { $0.size = size }
        }
        item.desk.requestPin = { [weak self] in self?.edit(key) { $0.pinned.toggle() } }
        item.desk.requestDisable = { [weak self] in self?.enable(key, false) }
        item.desk.redraw = { [weak self] in self?.invalidate(key) }
        item.desk.menuChanged = { [weak self] in
            guard let self, !self.terminating, self.prefs[key].inBar, self.live[key] != nil else { return }
            self.onMenuChange()
        }
        item.panel.finished = { [weak self] in self?.finishedMoving(key) }
        let frame = initialFrame(item)
        item.draw(prefs, frame: frame)
        item.start(hidden: hidden)
        prefs[key].origin = frame.origin
        save()
    }
    private func initialFrame(_ item: RunningCard) -> CGRect {
        let choice = prefs[item.key]
        let size = item.dimensions(choice.size)
        if let origin = choice.origin, origin.x.isFinite, origin.y.isFinite {
            let original = CGRect(origin: origin, size: size)
            if let fitted = ScreenPlacement.fitted(original, in: screens) { return fitted }
        }
        let a = area
        let id = item.key.id
        let others = live.values.filter { $0.key != item.key }.map { $0.panel.frame }
        if let free = CardGrid.pack([id:size], order:[id], area:a, anchor:CGPoint(x:a.minX,y:a.maxY), obstacles:others)[id] {
            return free
        }
        message = "当前屏幕空间不足，请缩小卡片或切换屏幕后重新排列。"
        return CGRect(x:a.minX,y:a.maxY-size.height,width:size.width,height:size.height)
    }
    func invalidate(_ key: Module) {
        guard pending.insert(key).inserted else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pending.remove(key) != nil else { return }
            let before = self.live[key]?.panel.frame.size
            self.rebuild(key)
            if self.prefs.autoArrange && before != self.live[key]?.panel.frame.size { self.arrange() }
            self.save()
        }
    }
    private func rebuild(_ key: Module) {
        guard let item = live[key], !terminating else { return }
        let frame = item.panel.frame
        let size = item.dimensions(prefs[key].size)
        let bounds = item.panel.screen?.visibleFrame ?? area
        let origin = CGPoint(x: max(bounds.minX, min(frame.minX, bounds.maxX-size.width)),
                             y: max(bounds.minY, min(frame.maxY-size.height, bounds.maxY-size.height)))
        item.draw(prefs, frame: CGRect(origin: origin, size: size))
        if prefs[key].origin != origin { prefs[key].origin = origin }
    }
    func edit(_ key: Module, _ update: (inout Choice) -> Void) {
        var choice = prefs[key]
        update(&choice)
        guard choice != prefs[key] else { return }
        let resized = choice.size != prefs[key].size
        let menuChanged = choice.inBar != prefs[key].inBar
        prefs[key] = choice
        rebuild(key)
        if resized && prefs.autoArrange { arrange() }
        save()
        if menuChanged { onMenuChange() }
    }
    func change(_ update: (inout Preferences) -> Void, deferred: Bool = false) {
        var next = prefs
        update(&next)
        guard next != prefs else { return }
        let old = prefs
        prefs = next
        draft?.cancel()
        if deferred {
            let task = DispatchWorkItem { [weak self] in self?.flushAppearance() }
            draft = task
            DispatchQueue.main.asyncAfter(deadline:.now() + 0.18, execute:task)
            return
        }
        if draft != nil || next.lightweight != old.lightweight || old.glass != next.glass {
            flushAppearance()
            onMenuChange()
        } else if next.order != old.order {
            onMenuChange()
        }
        save()
    }
    private func flushAppearance() {
        draft = nil
        for key in prefs.enabled { rebuild(key) }
        save()
    }
    private func move(_ key: Module, to frame: CGRect) {
        guard let item = live[key], frame != item.panel.frame else { return }
        item.panel.setFrame(frame,display:true)
        item.recordFrame()
        prefs[key].origin = frame.origin
    }
    private func finishedMoving(_ key: Module) {
        guard let item = live[key] else { return }
        let a = item.panel.screen?.visibleFrame ?? area
        if prefs.snap {
            let r = CardGrid.snapped(item.panel.frame, area: a, anchor: CGPoint(x:a.minX+20,y:a.maxY-20))
            move(key, to:r)
        }
        item.recordFrame()
        prefs[key].origin = item.panel.frame.origin
        save()
    }
    func arrangement() -> [String:CGRect] {
        let a = area
        let sizes = Dictionary(uniqueKeysWithValues: live.map { ($0.key.id, $0.value.panel.frame.size) })
        var frames = CardGrid.pack(sizes, order:prefs.enabled.map(\.id), area:a, anchor:CGPoint(x:a.minX,y:a.maxY))
        if prefs.right {
            frames = frames.mapValues { r in CGRect(x:a.maxX-(r.maxX-a.minX),y:r.minY,width:r.width,height:r.height) }
        }
        return frames
    }
    func arrange() {
        let frames = arrangement()
        guard frames.count == live.count else { message = "没有足够的可用空间，保留原位置。"; return }
        guard !live.isEmpty else { message = "请先选择要启用的卡片。"; return }
        guard live.contains(where: { frames[$0.key.id] != $0.value.panel.frame }) else { return }
        undo = live.mapValues { $0.panel.frame.origin }
        for key in prefs.enabled {
            if let frame = frames[key.id] { move(key, to:frame) }
        }
        save()
        message = "已排列 \(frames.count) 张卡片。"
    }
    func undoLayout() {
        for (key, origin) in undo {
            guard let item = live[key] else { continue }
            let r = CGRect(origin: origin, size: item.panel.frame.size)
            if let fitted = ScreenPlacement.fitted(r, in: screens) { move(key, to: fitted) }
        }
        undo = [:]
        message = "已恢复仍在可用屏幕中的原位置。"
        save()
    }
    func screensChanged() {
        // During wake, display geometry and the Dock often settle in several notifications.
        screenChange?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.applyScreenChange() }
        screenChange = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }
    private func applyScreenChange() {
        screenChange = nil
        let visible = screens
        guard !terminating, !visible.isEmpty else { return }
        if !NSScreen.screens.indices.contains(display) { display = 0 }
        if prefs.autoArrange { arrange(); return }
        for key in prefs.enabled {
            guard let item = live[key] else { continue }
            let fitted = ScreenPlacement.fitted(item.panel.frame, in: visible) ?? initialFrame(item)
            move(key, to: fitted)
        }
        save()
    }
    func showOptions(_ key: Module) {
        focus = key
        section = key.section
        open()
    }
    func stop() {
        terminating = true
        menuColors.flush()
        screenChange?.cancel()
        screenChange = nil
        draft?.cancel()
        draft = nil
        pending.removeAll()
        save()
        for item in live.values { item.stop() }
        live.removeAll()
    }
}
