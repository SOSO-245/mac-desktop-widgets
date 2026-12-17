import AppKit
import SwiftUI
import DeskCore

@MainActor final class ToolboxApp: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let host = DeskManager(preview: CommandLine.arguments.contains("--preview") || ProcessInfo.processInfo.environment["DESK_PREVIEW"] == "1", hidden: false)
    private var window: NSWindow?
    private var status: NSStatusItem?
    private var ticker: Timer?
    private var reopenAtStart = false
    func applicationDidFinishLaunching(_ notification: Notification) {
        let status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName:"square.grid.2x2", accessibilityDescription:"桌面工具箱")
        status.button?.imagePosition = .imageLeading
        status.button?.target = self
        status.button?.action = #selector(clicked)
        status.button?.sendAction(on:[.leftMouseUp,.rightMouseUp])
        self.status = status
        if !host.preview { AppUpdater.shared.attach(to: status) }
        host.open = { [weak self] in self?.open() }
        host.onMenuChange = { [weak self] in self?.refreshSchedule() }
        host.restore()
        if reopenAtStart || host.preview || host.live.isEmpty || CommandLine.arguments.contains("--settings") { open() }
    }
    private func refreshSchedule() {
        ticker?.invalidate()
        ticker = nil
        updateBar()
        guard host.prefs.enabled.contains(where:{host.prefs[$0].inBar}) else { return }
        let interval: Double = host.prefs.lightweight ? 15 : 3
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.updateBar() }
        }
        timer.tolerance = interval / 5
        RunLoop.main.add(timer, forMode:.common)
        ticker = timer
    }
    private func updateBar() {
        let names = host.prefs.enabled.filter { host.prefs[$0].inBar }
        let metrics = names.compactMap { key -> String? in
            guard let value = host.live[key]?.card.status(), !value.isEmpty else { return nil }
            return String(value.prefix(18))
        }
        let title = metrics.isEmpty ? "" : " " + metrics.prefix(3).joined(separator: "  ·  ") + (metrics.count > 3 ? " +\(metrics.count-3)" : "")
        if status?.button?.title != title { status?.button?.title = title }
        status?.button?.toolTip = "桌面工具箱 · 左键设置，右键开关卡片"
    }
    @objc private func clicked() {
        guard NSApp.currentEvent?.type == .rightMouseUp || NSEvent.modifierFlags.contains(.control) else { open(); return }
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) -> NSMenuItem {
            let item = NSMenuItem(title:title, action:action, keyEquivalent:"")
            item.target = self
            menu.addItem(item)
            return item
        }
        _ = add("桌面工具箱设置…",#selector(open))
        if !host.preview {
            let updates = add("检查更新…", #selector(AppUpdater.check))
            updates.target = AppUpdater.shared
            for key in host.prefs.enabled where host.live[key]?.card.condition() == .needsAccess {
                let link = add(key.name + " · 查看授权设置…", #selector(authorizeOptions(_:)))
                link.representedObject = key.rawValue
                link.image = NSImage(systemSymbolName: "key", accessibilityDescription: nil)
            }
        }
        menu.addItem(.separator())
        for key in host.prefs.order {
            let value = host.live[key]?.card.status() ?? ""
            let item = add(key.name + (value.isEmpty ? "" : "    " + String(value.prefix(60))),#selector(toggle(_:)))
            item.state = host.prefs[key].enabled ? .on : .off
            item.representedObject = key.rawValue
        }
        menu.addItem(.separator())
        _ = add("退出桌面工具箱",#selector(quit))
        guard let button = status?.button else { return }
        menu.popUp(positioning:nil, at:NSPoint(x:0,y:button.bounds.minY),in:button)
    }
    @objc private func authorizeOptions(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let key = Module(rawValue: raw) else { return }
        host.showOptions(key)
    }
    @objc private func toggle(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let key = Module(rawValue:raw) else { return }
        host.enable(key,!host.prefs[key].enabled)
    }
    @objc private func quit() { NSApp.terminate(nil) }
    @objc func open() {
        if status == nil { reopenAtStart = true; return }
        if window == nil {
            let frame = NSScreen.main?.visibleFrame.size ?? CGSize(width:1250,height:800)
            let size = NSSize(width:min(1140, max(820,frame.width-48)),height:min(820, max(500,frame.height-60)))
            let w = NSWindow(contentRect:NSRect(origin:.zero,size:size),styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
            w.isRestorable = false
            w.isReleasedWhenClosed = false
            w.title = host.preview ? "桌面工具箱 · 隔离预览" : "桌面工具箱"
            w.contentMinSize = CGSize(width:820,height:500)
            w.contentView = NSHostingView(rootView:ControlCenter(host:host))
            w.setContentSize(size)
            w.center()
            w.delegate = self
            window = w
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    func windowWillClose(_ notification: Notification) {
        // Release heavy settings content, including charts and embedded authorization views.
        window?.contentView = nil
        window = nil
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        open()
        return true
    }
    func applicationDidChangeScreenParameters(_ notification: Notification) { host.screensChanged() }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) {
        ticker?.invalidate()
        host.stop()
        if let status { NSStatusBar.system.removeStatusItem(status) }
    }
}

@main enum Main {
    @MainActor static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--self-test") {
            app.setActivationPolicy(.prohibited)
            DeskCheck.run()
            return
        }
        if !CommandLine.arguments.contains("--preview") {
            // Never launch a second sampler or compete with a legacy toolbox for panels.
            let existing = NSWorkspace.shared.runningApplications.filter { $0.processIdentifier != getpid() }
            if let previous = existing.first(where: { $0.bundleIdentifier == Bundle.main.bundleIdentifier }) {
                previous.activate(options: [])
                return
            }
            let old = Set(Module.allCases.map(\.id) + ["local.homeatlas.Toolbox", "local.homeatlas.Toolbox.Unified"])
            if existing.contains(where: { old.contains($0.bundleIdentifier ?? "") }) {
                let alert = NSAlert()
                alert.messageText = "旧版桌面卡片仍在运行"
                alert.informativeText = "请先退出旧工具箱和各张常驻卡片，避免重复采集。也可以打开不连接真实服务的隔离预览。"
                alert.addButton(withTitle:"退出")
                alert.addButton(withTitle:"隔离预览")
                guard alert.runModal() == .alertSecondButtonReturn else { return }
                setenv("DESK_PREVIEW","1",1)
            }
        }
        app.setActivationPolicy(.accessory)
        let delegate = ToolboxApp()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
