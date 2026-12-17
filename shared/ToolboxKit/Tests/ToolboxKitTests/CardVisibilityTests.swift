import AppKit
import XCTest
@testable import ToolboxKit

final class CardVisibilityTests: XCTestCase {
    func testWaterIsFreshForLessThanThreeSeconds() {
        let rect = CGRect(x: -240, y: 40, width: 164, height: 15)
        let fields = WaterGeometry(rect: rect, impact: 0).fields(at: 100)
        XCTAssertEqual(WaterGeometry.parse(fields, now: 102.999), rect)
        XCTAssertNil(WaterGeometry.parse(fields, now: 103))
        XCTAssertNil(WaterGeometry.parse(fields, now: 97))
        for key in ["x","y","width","height","updated"] {
            var values = fields
            values[key] = .nan
            XCTAssertNil(WaterGeometry.parse(values, now: 100))
            values[key] = .infinity
            XCTAssertNil(WaterGeometry.parse(values, now: 100))
            values[key] = nil
            XCTAssertNil(WaterGeometry.parse(values, now: 100))
        }
    }

    func testLegacyFieldsAndInvalidDimensions() {
        let legacy: [String: Double] = ["x":0, "y":0, "width": 344, "height":15, "updated":10]
        XCTAssertEqual(WaterGeometry.parse(legacy, now:11), CGRect(x:0,y:0,width:344,height:15))
        for key in ["width", "height"] {
            for invalid in [-1.0, 0, 1001] {
                var fields = legacy
                fields[key] = invalid
                XCTAssertNil(WaterGeometry.parse(fields, now:11))
            }
        }
    }

    // The panel never enters the window list. State changes are simulated inside the test process.
    @MainActor func testWindowOcclusionAndResume() async {
        _ = NSApplication.shared
        let window = MockPanel(contentRect: NSRect(x:12,y:10,width:164,height:164),
                               styleMask:.borderless, backing:.buffered, defer:true)
        let gate = CardVisibilityGate { _ in }
        gate.observe(window)
        XCTAssertTrue(gate.visible)
        for flag in [\MockPanel.shown, \.uncovered, \.activeSpace, \.notMiniaturized] {
            window[keyPath: flag] = false
            NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification, object:window)
            XCTAssertFalse(gate.visible)
            window[keyPath: flag] = true
            NotificationCenter.default.post(name:NSWindow.didChangeOcclusionStateNotification, object:window)
            XCTAssertTrue(gate.visible)
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.post(name:NSWorkspace.screensDidSleepNotification, object:nil)
        workspace.post(name:NSWorkspace.sessionDidResignActiveNotification, object:nil)
        XCTAssertFalse(gate.visible)
        workspace.post(name:NSWorkspace.screensDidWakeNotification, object:nil)
        XCTAssertFalse(gate.visible)
        workspace.post(name:NSWorkspace.sessionDidBecomeActiveNotification, object:nil)
        XCTAssertTrue(gate.visible)
        gate.observe(nil)
        XCTAssertFalse(gate.visible)
    }
}

@MainActor private final class MockPanel: NSPanel {
    var shown = true
    var uncovered = true
    var activeSpace = true
    var notMiniaturized = true
    override var isVisible: Bool { shown }
    override var isMiniaturized: Bool { !notMiniaturized }
    override var isOnActiveSpace: Bool { activeSpace }
    override var occlusionState: NSWindow.OcclusionState { uncovered ? [.visible] : [] }
}
