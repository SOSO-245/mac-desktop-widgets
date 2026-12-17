import AppKit
import ServiceManagement

/// App-owned login control. No credentials or business data cross this interface.
@MainActor public final class SuiteStartupBridge: NSObject {
    public static let shared = SuiteStartupBridge()
    private var active = false
    public func start() {
        guard !active else { return }; active = true
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(receive(_:)), name: ToolboxWire.startup, object: nil)
        publish()
    }
    @objc private func receive(_ notification: Notification) {
        guard let u=notification.userInfo, let id=Bundle.main.bundleIdentifier,
              u["target"] as? String == id, let action=u["action"] as? String else { return }
        var error: String? = nil
        #if !TOOLBOX_TESTING
        if action == "set", let enabled=u["enabled"] as? Bool {
            do {
                let status=SMAppService.mainApp.status
                if enabled && status != .enabled && status != .requiresApproval { try SMAppService.mainApp.register() }
                if !enabled && (status == .enabled || status == .requiresApproval) { try SMAppService.mainApp.unregister() }
            } catch let e { error="系统未接受设置（\((e as NSError).code)）" }
        } else if action != "query" { return }
        #endif
        // V1 expects a fresh disk receipt for a query or an explicit change.
        let legacy = u["protocol"] as? Int != 2
        let renew = legacy && (action == "set" || abs((lastLegacyWrite ?? .distantPast).timeIntervalSinceNow) >= 4)
        publish(error: error, legacy: renew)
    }

    private var lastLegacyWrite: Date?
    private var lastStatus: Int?
    private var lastError: String?
    public func publish(error: String? = nil, legacy: Bool = false) {
        guard let id = Bundle.main.bundleIdentifier else { return }
        #if TOOLBOX_TESTING
        let status = 0
        #else
        let status = SMAppService.mainApp.status.rawValue
        #endif
        var state: [String: Any] = ["id": id, "time": Date().timeIntervalSince1970, "status": status]
        if let error { state["error"] = error }
        if legacy || lastStatus != status || lastError != error {
            let dir = GridPreferences.folder.appendingPathComponent("startup")
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try JSONSerialization.data(withJSONObject: state).write(
                    to: dir.appendingPathComponent(id + ".json"), options: .atomic)
                if legacy { lastLegacyWrite = Date() }
                lastStatus = status
                lastError = error
            } catch { /* Keep last successful value and retry on the next query. */ }
        }
        state["pid"] = Int(getpid())
        DistributedNotificationCenter.default().postNotificationName(
            ToolboxWire.startupReply, object: id, userInfo: state, deliverImmediately: true)
    }

    public static func observe(_ callback: @escaping @MainActor ([String: Any]) -> Void) -> NSObjectProtocol {
        DistributedNotificationCenter.default().addObserver(
            forName: ToolboxWire.startupReply, object: nil, queue: .main
        ) { note in
            Task { @MainActor in
                guard let state = note.userInfo as? [String: Any],
                      let id = state["id"] as? String, let pid = state["pid"] as? Int32,
                      ToolboxWire.sender(id, pid: pid) else { return }
                callback(state)
            }
        }
    }
}
