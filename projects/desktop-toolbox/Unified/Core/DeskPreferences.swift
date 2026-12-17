import Foundation

/// Keep each card isolated. Never fall through to legacy defaults.
public enum DeskPreferences {
    private static let lock = NSLock()
    private static var stores: [String: UserDefaults] = [:]
    public static func store(_ id: String) -> UserDefaults {
        lock.lock()
        defer { lock.unlock() }
        if let cached = stores[id] { return cached }
        let preview = ProcessInfo.processInfo.environment["DESK_PREVIEW"] == "1"
            || CommandLine.arguments.contains("--preview") || CommandLine.arguments.contains("--self-test")
        let prefix = preview ? "local.toolbox.tests." + String(getpid()) : "local.homeatlas.DesktopSuite.cards"
        let domain = prefix + "." + id
        let store = UserDefaults(suiteName: domain)!
        stores[id] = store
        return store
    }
}
