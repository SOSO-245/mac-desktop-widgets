#if UNIFIED_DESK && HOME_ENERGY_TESTING
import Foundation
import CardHome
import DeskCore

/// Run the compiled public card with an empty, disposable home and network disabled.
@main struct HostedStartupTests {
    @MainActor static func main() async throws {
        let fm = FileManager.default
        let temporary = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TEST_HOME"]!)
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        precondition(appSupport.standardizedFileURL.path.hasPrefix(temporary.standardizedFileURL.path + "/"))
        precondition(CommandLine.arguments.contains("--self-test"))
        let connection = appSupport.appendingPathComponent("DesktopSuite/Home/connection.json")
        precondition(!fm.fileExists(atPath: connection.path))
        let context = DeskContext(id: "local.homeatlas.HomeEnergy", preview: false,
                                  defaults: DeskPreferences.store("local.homeatlas.HomeEnergy"))
        let card = CardHome.makeCard(context)
        card.start()
        card.visibility(true)
        card.refresh()
        _ = card.settings()
        for size in ["small", "medium", "large"] {
            context.size = size
            card.update()
            _ = card.view()
        }
        try await Task.sleep(nanoseconds: 200_000_000)
        precondition(card.condition() == .needsSetup)
        precondition(DeskSignals.shared.homeWeather == nil)
        precondition(!fm.fileExists(atPath: connection.path))
        card.visibility(false)
        card.stop()
        print("PASS empty public Home card, settings and three sizes, no connection created")
    }
}
#endif
