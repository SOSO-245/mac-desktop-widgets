import AppKit
import SwiftUI
import DeskCore
import ToolboxKit

@MainActor final class DeskPanel: NSPanel {
    var locked = false
    var finished: () -> Void = {}
    weak var ownerCard: RunningCard?
    private var drag: (CGPoint, CGPoint)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .rightMouseDown where event.modifierFlags.contains(.option):
            if let ownerCard, let view = contentView {
                NSMenu.popUpContextMenu(ownerCard.quickMenu(), with: event, for: view)
                return
            }
        case .leftMouseDown:
            if !locked { drag = (NSEvent.mouseLocation, frame.origin) }
        case .leftMouseDragged:
            if let (start, origin) = drag, !locked {
                let p = NSEvent.mouseLocation
                if hypot(p.x - start.x, p.y - start.y) > 3 {
                    setFrameOrigin(CGPoint(x: origin.x + p.x - start.x, y: origin.y + p.y - start.y))
                    return
                }
            }
        case .leftMouseUp:
            if let (_, origin) = drag, frame.origin != origin { finished() }
            drag = nil
        default: break
        }
        super.sendEvent(event)
    }
}

private struct Presentation: Hashable {
    let size: String
    let locked, glass, economy, pinned: Bool
}

private struct GlassSurface: View {
    let content: AnyView
    let glass, economy: Bool
    let brightness, transparency: Double
    var body: some View {
        ZStack {
            if glass {
                if !economy { Rectangle().fill(.ultraThinMaterial) }
                let tint = (brightness + 100) / 200
                LinearGradient(colors: [
                    Color(white: max(0.07, min(0.85, tint + 0.07))),
                    Color(white: max(0.04, min(0.8, tint - 0.17)))
                ], startPoint: .topLeading, endPoint: .bottomTrailing)
                .opacity((1 - transparency / 100) * (economy ? 1 : 0.76))
            }
            content
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            if glass {
                RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.19), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .containerShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .environment(\.deskEconomy, economy)
        .environment(\.colorScheme, .dark)
    }
}

@MainActor final class RunningCard: NSObject {
    let key: Module
    let desk: DeskContext
    let card: DeskCard
    let panel: DeskPanel
    private(set) var ended = false
    private var lastVisibility: Bool?
    private lazy var gate = CardVisibilityGate { [weak self] shown in self?.visibility(shown) }
    init(_ key: Module, prefs: Preferences, preview: Bool) {
        self.key = key
        let d = DeskContext(id: key.id, preview: preview, defaults: DeskPreferences.store(key.id))
        Self.sync(d, key, prefs)
        desk = d
        let p = DeskPanel(contentRect: .zero, styleMask: [.borderless,.nonactivatingPanel],
                          backing: .buffered, defer: false)
        p.identifier = NSUserInterfaceItemIdentifier(key.id)
        p.title = key.name
        p.isReleasedWhenClosed = false
        p.isRestorable = false
        p.isExcludedFromWindowsMenu = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        p.becomesKeyOnlyIfNeeded = true
        panel = p
        d.panel = p
        card = key.make(d)
        super.init()
        panel.ownerCard = self
    }
    func quickMenu() -> NSMenu {
        let menu = NSMenu(title: key.name)
        func add(_ title: String, _ id: String, _ selected: Bool = false) {
            let item = NSMenuItem(title: title, action: #selector(performQuickAction(_:)), keyEquivalent: "")
            item.representedObject = id
            item.state = selected ? .on : .off
            item.target = self
            menu.addItem(item)
        }
        add(key.name + "设置…", "settings")
        if key != .vitals { add("刷新数据", "refresh") }
        menu.addItem(.separator())
        for (name, size) in [("小号","small"),("中号","medium"),("大号","large")] {
            add(name, size, desk.size == size)
        }
        menu.addItem(.separator())
        add("锁定位置", "lock", desk.locked)
        add("始终置顶", "pin", desk.pinned)
        menu.addItem(.separator())
        add("关闭这张卡片", "close")
        return menu
    }
    @objc func performQuickAction(_ item: NSMenuItem) {
        guard !ended, let id = item.representedObject as? String else { return }
        switch id {
        case "settings": desk.showSettings()
        case "refresh": card.refresh()
        case "small", "medium", "large": desk.resize(id)
        case "lock": desk.toggleLock()
        case "pin": desk.togglePin()
        case "close": desk.disable()
        default: break
        }
    }
    private static func sync(_ d: DeskContext, _ key: Module, _ prefs: Preferences) {
        d.size = prefs[key].size
        d.locked = prefs[key].locked
        d.pinned = prefs[key].pinned
        d.glass = prefs.glass
        d.brightness = prefs.brightness
        d.transparency = prefs.transparency
        d.lightweight = prefs.lightweight
        d.menuActive = prefs[key].inBar
    }
    func dimensions(_ size: String) -> CGSize {
        if size == "small" { return CGSize(width: card.smallWidth(), height: 164) }
        return CGSize(width: 344, height: size == "large" ? 344 : 164)
    }
    func draw(_ prefs: Preferences, frame: CGRect) {
        guard !ended else { return }
        Self.sync(desk, key, prefs)
        panel.locked = desk.locked
        panel.hasShadow = !prefs.lightweight
        panel.level = prefs[key].pinned ? .floating : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        desk.frame = frame
        panel.setFrame(frame, display: false)
        card.update()
        let presentation = Presentation(size: desk.size, locked: desk.locked, glass: desk.glass, economy: desk.lightweight, pinned: desk.pinned)
        let surface = GlassSurface(content: AnyView(card.view().id(presentation)), glass: desk.glass, economy: desk.lightweight,
                                   brightness: desk.brightness, transparency: desk.transparency)
            .frame(width: frame.width, height: frame.height)
            .environment(\.deskPreview, desk.preview)
            .defaultAppStorage(desk.defaults)
        if let h = panel.contentView as? NSHostingView<AnyView> {
            h.rootView = AnyView(surface)
        } else {
            let h = NSHostingView(rootView: AnyView(surface))
            h.sizingOptions = []
            h.frame = CGRect(origin: .zero, size: frame.size)
            h.autoresizingMask = [.width,.height]
            panel.contentView = h
        }
        panel.setFrame(frame, display: true)
        recordFrame()
    }
    func start(hidden: Bool) {
        card.start()
        gate.observe(panel)
        if !hidden { panel.orderFrontRegardless() }
        visibility(gate.visible)
    }
    func visibility(_ shown: Bool) {
        guard !ended, shown != lastVisibility else { return }
        lastVisibility = shown
        card.visibility(shown)
    }
    func recordFrame() {
        guard !ended else { return }
        desk.frame = panel.frame
        if DeskSignals.shared.frames[key.id] != panel.frame { DeskSignals.shared.frames[key.id] = panel.frame }
        card.moved()
    }
    func stop() {
        guard !ended else { return }
        ended = true
        gate.observe(nil)
        desk.requestSize = { _ in }
        desk.requestPin = {}
        desk.requestDisable = {}
        desk.redraw = {}
        desk.present = {}
        desk.lockChanged = {}
        panel.ownerCard = nil
        panel.finished = {}
        panel.orderOut(nil)
        card.visibility(false)
        card.stop()
        panel.contentView = nil
        desk.panel = nil
        panel.close()
        DeskSignals.shared.remove(key.id)
    }
}
