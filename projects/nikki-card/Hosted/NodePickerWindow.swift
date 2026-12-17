import AppKit
import SwiftUI

@MainActor
final class NikkiNodePicker: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private weak var monitor: MonitorCoordinator?

    func show(monitor: MonitorCoordinator) {
        if window == nil {
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 590, height: 500),
                                 styleMask: [.titled, .closable], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.title = "Nikki · 切换节点"
            panel.delegate = self
            panel.contentView = NSHostingView(rootView: NodePickerView(monitor: monitor))
            panel.center()
            self.monitor = monitor
            window = panel
        }
        monitor.refresh()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow, panel === window else { return }
        panel.delegate = nil
        panel.contentView = nil
        window = nil
        monitor?.nodePickerClosed()
        monitor = nil
    }
}
