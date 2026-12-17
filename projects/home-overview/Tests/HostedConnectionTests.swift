#if HOME_ENERGY_TESTING && UNIFIED_DESK
import Foundation
import LocalAuthentication
import Security

private final class MemoryPreferences: UserDefaults {
    var values: [String: String] = [:]
    override func string(forKey key: String) -> String? { values[key] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value as? String }
    override func removeObject(forKey key: String) { values.removeValue(forKey: key) }
}

@main struct HostedConnectionTests {
    typealias Failure = HomeConnection.Failure

    static func expect(_ failure: Failure? = nil, _ operation: () throws -> Void) {
        do {
            try operation()
            fatalError("操作应被拒绝")
        } catch {
            if let failure { precondition((error as? Failure) == failure) }
        }
    }

    static func main() throws {
        let fm = FileManager.default
        let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: directory) }
        let file = directory.appendingPathComponent("hosted.json")
        let original = directory.appendingPathComponent("original.json")
        func load() throws -> HomeConnection? { try HomeConnection.load(file: file, original: original) }
        var first = Settings()
        precondition(first.address.isEmpty && first.entities.count == 5)
        expect { try first.validate() }
        first.address = "https://first.invalid:8123"
        let missing = try load()
        precondition(missing == nil)
        expect(.missing) { _ = try HomeConnection.plan(first, current: missing, replacing: false) }
        try JSONEncoder().encode(first).write(to: original)
        let noImplicitImport = try load()
        precondition(noImplicitImport == nil)
        let migrated = try HomeConnection.legacySettings(original: original)
        precondition(!fm.fileExists(atPath: file.path))
        precondition(migrated.legacy && migrated.account == "ha")
        let preferences = MemoryPreferences()
        var firstLaunch = HomeConnection.Startup()
        precondition(!firstLaunch.allowInteraction(for: migrated, defaults: preferences))
        migrated.setAutomaticAuthorization(true, defaults: preferences)
        precondition(preferences.values == [
            "hostedHA.autoAuthorize.v1": "778b5647a0962bc79c0563f209b9119c84abb3cde865605d1afe92b17569a519"
        ])
        precondition(!firstLaunch.allowInteraction(for: migrated, defaults: preferences))
        var nextLaunch = HomeConnection.Startup()
        precondition(nextLaunch.allowInteraction(for: migrated, defaults: preferences))
        precondition(!nextLaunch.allowInteraction(for: migrated, defaults: preferences))
        migrated.handleAuthorizationFailure(.unavailable, defaults: preferences)
        precondition(migrated.automaticAuthorization(defaults: preferences))
        migrated.setAutomaticAuthorization(false, defaults: preferences)
        precondition(preferences.values.isEmpty)

        // No Security calls. Inspect each request before simulating its response.
        for status in [errSecItemNotFound, errSecMissingEntitlement] {
            var calls = 0
            expect(.requiresAccess) {
                _ = try migrated.read(interactive: false) { query in
                    calls += 1
                    let context = query[kSecUseAuthenticationContext as String] as! LAContext
                    precondition(context.interactionNotAllowed)
                    if calls == 1 {
                        precondition(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
                        return (status, nil)
                    }
                    precondition(query[kSecReturnData as String] == nil)
                    return (errSecSuccess, nil)
                }
            }
            precondition(calls == 2)
        }
        expect(.missing) { _ = try migrated.read(interactive: false) { _ in (errSecItemNotFound, nil) } }
        expect(.requiresAccess) { _ = try migrated.read(interactive: false) { _ in (errSecInteractionNotAllowed, nil) } }
        expect(.unavailable) { _ = try migrated.read(interactive: false) { _ in (errSecNotAvailable, nil) } }
        for denied in [errSecAuthFailed, errSecUserCanceled] {
            migrated.setAutomaticAuthorization(true, defaults: preferences)
            var startup = HomeConnection.Startup()
            let interactive = startup.allowInteraction(for: migrated, defaults: preferences)
            precondition(interactive)
            expect(.denied) {
                _ = try migrated.read(interactive: interactive) { query in
                    let context = query[kSecUseAuthenticationContext as String] as! LAContext
                    precondition(!context.interactionNotAllowed)
                    precondition(query[kSecReturnData as String] as? Bool == true)
                    return (query[kSecUseDataProtectionKeychain as String] == nil ? denied : errSecItemNotFound, nil)
                }
            }
            migrated.handleAuthorizationFailure(Failure.readStatus(denied), defaults: preferences)
            precondition(preferences.values.isEmpty)
            var restart = HomeConnection.Startup()
            precondition(!restart.allowInteraction(for: migrated, defaults: preferences))
        }
        let fixture = try migrated.read(interactive: false) { query in
            precondition(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
            return (errSecSuccess, Data("fixture".utf8))
        }
        precondition(fixture == "fixture")

        let saved = try HomeConnection.plan(first, current: migrated, replacing: false)
        try saved.commit(file: file)
        let attrs = try fm.attributesOfItem(atPath: file.path)
        precondition(attrs[.posixPermissions] as? Int == 0o600)
        let initial = try Data(contentsOf: file)
        var other = first
        var accounts: Set<String> = [migrated.account]
        for address in ["https://second.invalid:8123", "http://first.invalid:8123",
                        "https://first.invalid:8124", "https://first.invalid:8123/ha"] {
            other.address = address
            migrated.setAutomaticAuthorization(true, defaults: preferences)
            let changed = HomeConnection(settings: other, legacy: true)
            precondition(!changed.automaticAuthorization(defaults: preferences))
            precondition(!HomeConnection.reconcileAuthorization(changed, defaults: preferences))
            precondition(preferences.values.isEmpty)
            expect(.addressChanged) { _ = try HomeConnection.plan(other, current: saved, replacing: false) }
            let fresh = try HomeConnection.plan(other, current: saved, replacing: true)
            precondition(accounts.insert(fresh.account).inserted)
            expect { try fresh.commit(file: file.appendingPathComponent("invalid")) }
            let preserved = try Data(contentsOf: file)
            precondition(preserved == initial)
        }
        try JSONEncoder().encode(other).write(to: original)
        expect(.addressChanged) { _ = try load() }
        let independent = try HomeConnection.plan(first, current: saved, replacing: true)
        let isolated = try independent.read(interactive: false) { query in
            precondition(query[kSecAttrService as String] as? String == "local.homeatlas.DesktopSuite.ha-token")
            return (errSecSuccess, Data("fixture".utf8))
        }
        precondition(isolated == "fixture")
        migrated.setAutomaticAuthorization(true, defaults: preferences)
        precondition(!HomeConnection.reconcileAuthorization(independent, defaults: preferences))
        independent.setAutomaticAuthorization(true, defaults: preferences)
        migrated.handleAuthorizationFailure(.denied, defaults: preferences)
        precondition(HomeConnection.reconcileAuthorization(independent, defaults: preferences))
        precondition(!HomeConnection.reconcileAuthorization(nil, defaults: preferences))
        precondition(preferences.values.isEmpty)
        try independent.commit(file: file)
        let reloaded = try load()!
        precondition(reloaded.account == independent.account && reloaded.settings.address == first.address)
        try Data("invalid".utf8).write(to: file)
        expect { _ = try load() }
        print("PASS: opt-in, once per launch, refusal reset, endpoint binding, failed save and independent config")
    }
}
#endif
