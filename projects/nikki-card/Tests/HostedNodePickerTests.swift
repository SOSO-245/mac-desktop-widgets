import AppKit
import ObjectiveC

// Capture the real SwiftUI host without presenting any window or starting the monitor.
@MainActor private enum Fixture { static var presented: NSWindow? }
extension NSWindow {
    @objc fileprivate func captureNodePanel(_ sender: Any?) { Fixture.presented = self }
}

@main enum HostedNodePickerTests {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let normal = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.makeKeyAndOrderFront(_:)))!
        let capture = class_getInstanceMethod(NSWindow.self, #selector(NSWindow.captureNodePanel(_:)))!
        method_exchangeImplementations(normal, capture)
        defer { method_exchangeImplementations(normal, capture) }

        let picker = NikkiNodePicker()
        weak var previousRoot: NSView?
        weak var previousWindow: NSWindow?
        weak var previousMonitor: MonitorCoordinator?
        for turn in 0..<6 {
            autoreleasepool {
                let monitor = MonitorCoordinator(profiles: ConnectionProfiles())
                previousMonitor = monitor
                picker.show(monitor: monitor)
                let current = Fixture.presented!
                previousWindow = current
                previousRoot = current.contentView
                precondition(!current.isVisible && current.delegate === picker && previousRoot != nil)
                picker.show(monitor: monitor)
                precondition(Fixture.presented === current && current.contentView === previousRoot)
                if turn.isMultiple(of: 2) { current.close() } else { picker.close() }
                picker.close()
                precondition(current.contentView == nil && current.delegate == nil)
                precondition(monitor.nodeTestMessage.isEmpty && monitor.api == nil)
                Fixture.presented = nil
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
            precondition(previousRoot == nil, "Closed picker retained SwiftUI tree")
            precondition(previousMonitor == nil, "Closed picker retained monitor or observer")
            precondition(previousWindow == nil, "Closed picker retained NSWindow")
        }
        print("PASS 6 Nikki picker close/reopen cycles including weak window, host and monitor references")
    }
}
