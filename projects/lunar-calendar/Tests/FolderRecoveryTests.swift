#if CALENDAR_FOLDER_TESTING && UNIFIED_DESK
import Foundation

// Link CalendarCloudSync.swift without instantiating the actual app model or opening any window.
@MainActor final class CalendarModel {
    var data = CalendarUserData()
    func apply(_ next: CalendarUserData) -> Bool { fatalError("Unexpected sync") }
}
@MainActor final class AppSettingsController {
    static let shared = AppSettingsController()
    func show(_ page: String) { fatalError("Unexpected UI") }
}

private final class MemoryDefaults: UserDefaults {
    var values: [String: Any] = [:]
    var writes = 0
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func set(_ value: Any?, forKey key: String) { writes += 1; values[key] = value }
}

@main struct FolderRecoveryTests {
    static func main() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let drive = root.appendingPathComponent("Drive", isDirectory: true)
        let valid = drive.appendingPathComponent("Calendar", isDirectory: true)
        let sibling = root.appendingPathComponent("Drive-other", isDirectory: true)
        try fm.createDirectory(at: valid, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        try fm.createDirectory(at: sibling, withIntermediateDirectories: true)
        let link = drive.appendingPathComponent("escape")
        try fm.createSymbolicLink(at: link, withDestinationURL: sibling)
        let file = drive.appendingPathComponent("file")
        try Data().write(to: file)

        let defaults = MemoryDefaults()
        let legacy = "calendarSync.folderBookmark.v1", hosted = "desktopSuite.calendarSync.folderBookmark.v1"
        let old = Data([1]), fresh = Data([2])
        var access = CalendarSyncFolders(defaults: defaults, drive: drive)
        var count = 0
        func check(_ matches: Bool, _ label: String) {
            precondition(matches, label)
            count += 1
        }
        func reject(_ operation: () throws -> Void) {
            do { try operation(); fatalError("Unexpected approval") } catch { count += 1 }
        }

        let incompatible = CocoaError(.fileReadNoPermission)
        var active = 0, begins = 0, ends = 0, creations = 0, plain = 0, scoped = 0
        var refuses = true, stale = false, allowed = true, renewable = true
        var destination = valid
        access.resolve = { _, options in
            precondition(options.contains(.withoutUI) && options.contains(.withoutMounting))
            if options.contains(.withSecurityScope) {
                scoped += 1
                if refuses { throw incompatible }
            } else { plain += 1 }
            return (destination, stale)
        }
        access.beginAccess = { _ in
            begins += 1
            if allowed { active += 1 }
            return allowed
        }
        access.endAccess = { _ in active -= 1; ends += 1; precondition(active == 0) }
        access.makeBookmark = { _ in
            precondition(active == 1)
            creations += 1
            if !renewable { throw incompatible }
            return fresh
        }

        defaults.values[legacy] = old
        check(access.automatic == nil && access.resumable == nil, "old bookmark alone is not opt-in")
        defaults.values["calendarSync.enabled.v1"] = true
        check(access.automatic == nil && access.resumable == nil, "old flags cannot authorize public host")
        reject { _ = try access.restore(old) }
        check(access.suggestion(old) == valid && scoped == 1 && plain == 1, "plain resolution is only a hint")
        let cancelled = try access.acceptSelection(nil)
        check(cancelled == nil && access.automatic == nil, "cancellation cannot reconnect")
        check(defaults.writes == 0 && begins == 0 && creations == 0, "no writes or access before confirmation")

        for invalid in [drive, sibling, file, link, drive.appendingPathComponent("missing")] {
            destination = invalid
            check(access.suggestion(old) == nil, "invalid hint")
            reject { _ = try access.acceptSelection(invalid) }
        }
        check(active == 0 && begins == ends && defaults.writes == 0, "reject invalid selections without leaks")
        destination = valid
        refuses = false
        allowed = false
        reject { _ = try access.restore(old) }
        check(begins == ends + 1 && active == 0 && defaults.writes == 0, "no stop or save on denied scope")
        allowed = true
        stale = true
        renewable = false
        reject { _ = try access.restore(old) }
        check(active == 0 && defaults.writes == 0 && access.automatic == nil, "stale renewal failure")
        renewable = true
        let confirmed = try access.acceptSelection(valid)
        check(confirmed == valid && access.automatic == fresh && active == 0, "explicit confirmation enables")
        check(defaults.data(forKey: legacy) == old && defaults.data(forKey: hosted) == fresh, "preserve old bookmark")

        let writes = defaults.writes
        _ = try access.restore(fresh)
        check(defaults.writes == writes + 1 && active == 0, "stale renewal writes just the bookmark")
        stale = false
        _ = try access.restore(fresh)
        check(defaults.writes == writes + 1 && active == 0, "fresh bookmark is not rewritten")
        access.disable()
        check(access.automatic == nil && access.resumable == fresh, "disable wins over old enabled flag")

        defaults.values[hosted] = nil
        defaults.values["desktopSuite.calendarSync.enabled.v1"] = true
        check(access.automatic == nil, "own bookmark is mandatory even if an old one exists")
        check(active == 0 && begins == ends + 1, "balance all successful scopes")

        var records = CalendarUserData()
        records.birthdays = [Birthday(name: "示例", month: 1, day: 1, lunar: false, contactID: "fixture")]
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        records.schedules = [ScheduleItem(title: "示例日程", start: start, end: start.addingTimeInterval(3600),
                                           systemEventID: "fixture")]
        let original = try JSONEncoder().encode(records)
        try original.write(to: file)
        let imported = try CalendarDataStore.importingLegacy(into: CalendarUserData(), from: file)
        check(imported.birthdays.count == 1 && imported.birthdays[0].contactID == nil, "no contact links")
        check(imported.schedules.count == 1 && imported.schedules[0].systemEventID == nil, "no event links")
        reject { _ = try CalendarDataStore.importingLegacy(into: imported, from: file) }
        reject { _ = try CalendarDataStore.importingLegacy(into: CalendarUserData(), from: link) }
        check(try Data(contentsOf: file) == original, "original remains intact")
        try Data("invalid".utf8).write(to: file)
        reject { _ = try CalendarDataStore.importingLegacy(into: CalendarUserData(), from: file) }
        print("PASS \(count) isolated folder recovery checks; no real bookmarks, UI or cloud")
    }
}
#endif
