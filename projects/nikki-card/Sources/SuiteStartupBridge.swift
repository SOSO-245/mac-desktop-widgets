import AppKit
import ServiceManagement

/// App-owned login control. No credentials or business data cross this interface.
@MainActor final class SuiteStartupBridge: NSObject {
    static let shared = SuiteStartupBridge()
    private var active = false
    func start() {
        guard !active else { return }; active = true
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(receive(_:)), name: Notification.Name("local.homeatlas.startup.command.v1"), object: nil)
        publish()
    }
    @objc private func receive(_ notification: Notification) {
        guard let u=notification.userInfo, let id=Bundle.main.bundleIdentifier,
              u["target"] as? String == id, let action=u["action"] as? String else { return }
        var error: String? = nil
        if action == "set", let enabled=u["enabled"] as? Bool {
            do {
                let status=SMAppService.mainApp.status
                if enabled && status != .enabled && status != .requiresApproval { try SMAppService.mainApp.register() }
                if !enabled && (status == .enabled || status == .requiresApproval) { try SMAppService.mainApp.unregister() }
            } catch let e { error="系统未接受设置（\((e as NSError).code)）" }
        } else if action != "query" { return }
        publish(error:error)
    }
    func publish(error: String? = nil) {
        guard let id=Bundle.main.bundleIdentifier else { return }
        let dir=FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/HomeAtlasToolbox/startup")
        do {
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
            var state:[String:Any] = ["id":id,"status":SMAppService.mainApp.status.rawValue,"time":Date().timeIntervalSince1970]
            if let error { state["error"]=error }
            try JSONSerialization.data(withJSONObject:state).write(to:dir.appendingPathComponent(id+".json"),options:.atomic)
        } catch { /* Missing status is reported as unavailable by Toolbox. */ }
    }
}
