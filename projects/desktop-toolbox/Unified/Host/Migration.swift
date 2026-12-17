import AppKit
import DeskCore
import ToolboxKit

/// Fixture compatibility only. Public startup reads only DesktopSuite preferences.
enum LegacyDesktop {
    struct Draft: Decodable {
        let order: [String]
        let edge: String
    }
    static func read(from folder: URL, now: Date = Date(),
                     domain: (Module) -> UserDefaults) throws -> Preferences {
        func decode<T: Decodable>(_ name: String) throws -> T {
            let file = folder.appendingPathComponent(name)
            let data = try Data(contentsOf: file)
            guard data.count <= 16384 else { throw CocoaError(.fileReadCorruptFile) }
            return try JSONDecoder().decode(T.self, from: data)
        }
        let grid: GridPreferences = try decode("grid.json")
        let draft: Draft = try decode("draft.json")
        var result = Preferences()
        result.order = draft.order.compactMap { id in Module.allCases.first { $0.id == id } }
        guard result.order.count == Module.allCases.count, Set(result.order) == Set(Module.allCases) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        result.snap = grid.snap
        result.autoArrange = grid.automatic
        result.right = draft.edge == "right"
        for key in result.order {
            let state: CardPresence = try decode("status/" + key.id + ".json")
            guard state.id == key.id, state.frame.valid, abs(state.updated.timeIntervalSince(now)) <= 300,
                  ["small", "medium", "large"].contains(state.size) else { throw CocoaError(.fileReadCorruptFile) }
            let old = domain(key)
            var choice = Choice()
            choice.enabled = state.visible
            choice.size = state.size
            choice.initialized = true
            choice.origin = state.frame.rect.origin
            switch key {
            case .calendar, .home, .codex:
                choice.locked = old.bool(forKey: "desktopCard.locked")
                choice.pinned = old.bool(forKey: "desktopCard.top")
            case .vitals:
                choice.locked = old.bool(forKey: "locked")
                choice.pinned = old.bool(forKey: "top")
            case .nikki, .vpn:
                choice.locked = old.bool(forKey: "positionLocked")
                choice.pinned = old.bool(forKey: "alwaysOnTop")
            case .api:
                choice.locked = old.object(forKey: "locked") as? Bool ?? true
                choice.pinned = (old.object(forKey: "pinned") as? Bool)
                    ?? (old.object(forKey: "alwaysOnTop") as? Bool) ?? old.bool(forKey: "top")
            }
            if result.enabled.isEmpty && state.visible {
                result.glass = state.glass ?? result.glass
                result.brightness = min(100, max(-100, state.brightness ?? result.brightness))
                result.transparency = min(100, max(0, state.transparency ?? result.transparency))
            }
            result[key] = choice
        }
        return result
    }

}
