#if UNIFIED_DESK
import Foundation
import LocalAuthentication
import Security

private final class FixtureReads: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Bool] = []
    func record(_ context: LAContext) { lock.withLock { values.append(!context.interactionNotAllowed) } }
    var interactive: [Bool] { lock.withLock { values } }
}

@main struct HostedStartupTests {
    @MainActor static func main() async throws {
        let defaults = UserDefaults(suiteName: "fixtures." + UUID().uuidString)!
        let port = Int(CommandLine.arguments[1])!
        let url = "http://127.0.0.1:\(port)"
        let connection = ConnectionSettings(endpoint: url, group: "test", provider: "Fixture")
        let profiles = ConnectionProfiles(entries: ["nikki": connection])
        let attempt = SubscriptionRefreshPolicy.key(endpoint: url, provider: "Fixture")
        let api = NikkiAPI(settings: connection, secret: "fixture")
        defer { api.close() }
        func wait(_ predicate: () -> Bool) async throws {
            for _ in 0..<150 {
                if predicate() { return }
                try await Task.sleep(for: .milliseconds(30))
            }
            throw URLError(.timedOut)
        }
        func waitForFlag(_ flag: String) async throws {
            for _ in 0..<100 {
                if try await api.json(["stats"])[flag] as? Bool == true { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            throw URLError(.timedOut)
        }
        func verifyWrites(_ expected: Int) async throws {
            try await Task.sleep(for: .milliseconds(80))
            let stats = try await api.json(["stats"])
            precondition(stats["writes"] as? Int == expected, "unexpected subscription request")
        }

        defaults.set(1800, forKey: "subscriptionRefreshSeconds")
        precondition(ConnectionProfiles.load(defaults).connection(.nikki).endpoint.isEmpty)
        defaults.set(Data("malformed".utf8), forKey: "connection")
        precondition(ConnectionProfiles.load(defaults).connection(.nikki).endpoint.isEmpty)
        defaults.set(try JSONEncoder().encode(connection), forKey: "connection")
        precondition(ConnectionProfiles.load(defaults).connection(.nikki) == connection)
        defaults.set(Data("malformed".utf8), forKey: "connectionProfiles")
        precondition(ConnectionProfiles.load(defaults).connection(.nikki).endpoint.isEmpty)
        precondition(ConnectionSettings().endpoint.isEmpty)
        precondition(Vault.service != Vault.hostedService)
        precondition(Vault.hostedService == "local.homeatlas.DesktopSuite.Nikki.controller")
        let silent = LAContext()
        silent.interactionNotAllowed = true
        for status in [errSecItemNotFound, errSecMissingEntitlement, errSecInteractionNotAllowed, errSecAuthFailed] {
            var lookups = 0
            let denied = try? Vault.readForHost(url, context: silent) { query in
                lookups += 1
                precondition(query[kSecAttrService as String] as? String == Vault.hostedService)
                precondition(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
                precondition((query[kSecUseAuthenticationContext as String] as? LAContext)?.interactionNotAllowed == true)
                return (status, nil)
            }
            precondition(lookups == 1 && denied == nil)
        }
        let protected = try Vault.readForHost(url, context: silent) { _ in (errSecSuccess, Data("fixture".utf8)) }
        precondition(protected == "fixture")
        let explicit = LAContext()
        explicit.interactionNotAllowed = false
        var allowed = 0
        let legacy = try Vault.readForHost(url, context: explicit) { query in
            allowed += 1
            if query[kSecUseDataProtectionKeychain as String] as? Bool == true { return (errSecMissingEntitlement, nil) }
            guard query[kSecAttrService as String] as? String == Vault.service else { return (errSecItemNotFound, nil) }
            return (errSecSuccess, Data("fixture".utf8))
        }
        precondition(allowed == 4 && legacy == "fixture")
        var rejected = 0
        let denied = try? Vault.readForHost(url, context: explicit) { _ in
            rejected += 1
            return (errSecUserCanceled, nil)
        }
        precondition(rejected == 1 && denied == nil)
        let empty = NikkiAPI(settings: connection, secret: "")
        precondition((try? empty.request(["proxies"])) == nil)
        empty.close()

        // A missing/corrupt profile cannot be armed. Preserve only a source-bound digest.
        precondition(!NikkiStartupAccess.set(true, source: .nikki, endpoint: url, defaults: defaults))
        profiles.save(defaults)
        let choice = MonitorCoordinator(profiles: profiles, refreshDefaults: defaults)
        precondition(!choice.restoreOnLaunch)
        choice.setRestoreOnLaunch(true)
        precondition(choice.restoreOnLaunch)
        let stored = defaults.data(forKey: "hosted.nikki.readOnLaunch.v1.nikki")
        precondition(stored?.count == 32 && stored != Data(url.utf8))
        let different = url.replacingOccurrences(of: "http:", with: "https:")
        precondition(!NikkiStartupAccess.set(true, source: .nikki, endpoint: different, defaults: defaults))
        precondition(!NikkiStartupAccess.enabled(source: .nikki, endpoint: different, defaults: defaults))
        var swapped = profiles
        swapped.selected = .metacubexd
        swapped.entries[swapped.selected.rawValue] = connection
        swapped.save(defaults)
        precondition(!MonitorCoordinator(profiles: swapped, refreshDefaults: defaults).restoreOnLaunch)
        precondition(!NikkiStartupAccess.enabled(source: .nikki, endpoint: url, defaults: defaults))
        profiles.save(defaults)
        for status in [errSecUserCanceled, errSecAuthFailed, errSecInteractionNotAllowed] {
            let reader = FixtureReads()
            let session = MonitorCoordinator(profiles: profiles, refreshDefaults: defaults)
            session.setRestoreOnLaunch(true)
            session.readCredential = { endpoint, context in
                reader.record(context)
                return try Vault.readForHost(endpoint, context: context) { _ in (status, nil) }
            }
            session.start()
            session.start()
            try await wait { session.needsAccess }
            precondition(reader.interactive == [true] && session.api == nil)
            let keepChoice = status == errSecInteractionNotAllowed
            precondition(session.restoreOnLaunch == keepChoice)
            precondition(MonitorCoordinator(profiles: profiles, refreshDefaults: defaults).restoreOnLaunch == keepChoice)
            session.refresh()
            session.start()
            try await wait { session.needsAccess }
            precondition(reader.interactive == [true, false])
            session.stop()
        }
        choice.setRestoreOnLaunch(false)
        precondition(!choice.restoreOnLaunch)

        let target = MonitorCoordinator(profiles: profiles, refreshDefaults: defaults)
        defer { target.stop() }
        // Test doubles are injected before start. Never call a real keychain.
        target.readCredential = { _, context in
            if context.interactionNotAllowed { throw APIError.message("fixture locked") }
            return "fixture"
        }
        target.start()
        try await wait { target.needsAccess }
        precondition(target.api == nil && !target.snapshot.isConnected)
        let before = try await api.json(["stats"])
        precondition(before["reads"] as? Int == 0)
        target.retryAccess()
        try await wait { !target.providers.isEmpty }
        precondition(!target.needsAccess && target.subscriptionRefreshInterval == 0)
        try await wait { target.snapshot.trafficComparison?.count == 1 }
        precondition(target.testingTarget?.node == "Auto")
        target.nodePickerClosed()
        precondition(target.testingTarget?.node == "Auto")
        _ = try await api.json(["release-auto"])
        try await wait { target.snapshot.latencyMS == 37 }
        target.testNode("Manual")
        try await waitForFlag("started")
        target.nodePickerClosed()
        try await waitForFlag("closed")
        precondition(target.testingTarget == nil && target.nodeTestMessage.isEmpty)
        precondition(target.nodeDelay("Manual") == nil && target.snapshot.latencyMS == 37)
        target.testNode("Manual")
        try await wait { target.nodeDelay("Manual") == 73 }
        target.nodePickerClosed()
        precondition(target.nodeTestMessage.isEmpty && target.snapshot.latencyMS == 37)
        for mode in [true, false, true] {
            target.setActivity(lightweight: mode, resting: false)
            precondition(target.snapshot.trafficComparison == nil)
            try await wait { target.snapshot.trafficComparison?.count == 1 }
            target.setActivity(lightweight: mode, resting: false)
            precondition(target.snapshot.trafficComparison?.count == 1)
        }
        target.setActivity(lightweight: true, resting: true)
        precondition(target.snapshot.trafficComparison == nil)
        target.refresh()
        try await verifyWrites(0)
        target.setActivity(lightweight: true, resting: false)
        try await wait { target.snapshot.trafficComparison?.count == 1 }
        target.refreshSubscription(manual: false)
        try await verifyWrites(0)
        precondition(defaults.object(forKey: attempt) == nil)

        target.refreshSubscription()
        try await wait { !target.subscriptionRefreshing }
        try await verifyWrites(1)
        precondition(target.subscriptionRefreshInterval == 0)
        defaults.removeObject(forKey: attempt)
        target.setSubscriptionRefreshInterval(1800)
        target.refreshSubscription(manual: false)
        target.setSubscriptionRefreshInterval(0)
        try await verifyWrites(1)
        precondition(defaults.object(forKey: attempt) == nil)

        target.setSubscriptionRefreshInterval(1800)
        target.refreshSubscription(manual: false)
        try await wait { !target.subscriptionRefreshing }
        try await verifyWrites(2)
        let same = MonitorCoordinator(profiles: profiles, refreshDefaults: defaults)
        precondition(same.subscriptionRefreshInterval == 1800)
        var other = profiles
        other.selected = .metacubexd
        other.entries[other.selected.rawValue] = connection
        let alternate = MonitorCoordinator(profiles: other, refreshDefaults: defaults)
        precondition(alternate.subscriptionRefreshInterval == 0)
        defaults.removeObject(forKey: attempt)
        target.refreshSubscription(manual: false)
        target.stop()
        try await verifyWrites(2)
        precondition(target.api == nil && !target.subscriptionRefreshing && !target.needsAccess)
        precondition(defaults.integer(forKey: "subscriptionRefreshSeconds") == 1800)
        // A previously opted-in provider schedule must not turn launch or manual refresh into a PUT.
        let reader = FixtureReads()
        let resumed = MonitorCoordinator(profiles: profiles, refreshDefaults: defaults)
        precondition(resumed.subscriptionRefreshInterval == 1800)
        resumed.setRestoreOnLaunch(true)
        resumed.setActivity(lightweight: true, resting: true)
        resumed.readCredential = { _, context in
            reader.record(context)
            return "fixture"
        }
        resumed.start()
        try await wait { !resumed.providers.isEmpty }
        resumed.refresh()
        try await verifyWrites(2)
        precondition(resumed.snapshot.isConnected && resumed.restoreOnLaunch && reader.interactive == [true])
        precondition(defaults.object(forKey: attempt) == nil)
        resumed.stop()
        print("PASS hosted startup, scoped restore, revocation, read-only refresh, denied credential, explicit retry, manual only, opt-in, source isolation, cancellation, picker vs card probes, cadence switching, resume and stop")
    }
}
#endif
