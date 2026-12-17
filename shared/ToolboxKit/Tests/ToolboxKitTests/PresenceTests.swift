import Foundation
import XCTest
@testable import ToolboxKit

final class PresenceTests: XCTestCase {
    private let id = "test.fixture.card"
    private let epoch = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func card(
        _ updated: Date, id: String? = nil, visible: Bool = true, size: String = "small",
        x: Double = -220, y: Double = 64, width: Double = 164, height: Double = 164,
        glass: Bool? = true, brightness: Double? = 0.8, transparency: Double? = 0.25,
        smallWidth: Double? = 164
    ) -> CardPresence {
        CardPresence(id: id ?? self.id, updated: updated, visible: visible, size: size,
                     frame: CardPlacement(NSRect(x: x, y: y, width: width, height: height)),
                     glass: glass, brightness: brightness, transparency: transparency, smallWidth: smallWidth)
    }

    private func makeStore() throws -> LayoutStore {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return LayoutStore(folder: root.appendingPathComponent("status"))
    }

    private func read(_ store: LayoutStore, for key: String) throws -> CardPresence {
        let file = store.folder.appendingPathComponent(key + ".json")
        return try JSONDecoder().decode(CardPresence.self, from: Data(contentsOf: file))
    }

    func testTenThousandTimestampChangesDoNotReplaceTheFirstFile() throws {
        var store = try makeStore()
        let original = card(epoch)
        XCTAssertTrue(try store.store(original))
        let file = store.folder.appendingPathComponent(id + ".json")
        let originalFile = try FileManager.default.attributesOfItem(atPath: file.path)
        var writes = 0
        for n in 1...10_000 {
            if try store.store(card(epoch.addingTimeInterval(Double(n) * 2))) { writes += 1 }
        }
        XCTAssertEqual(writes, 0)
        XCTAssertEqual(store.saved, original)
        XCTAssertEqual(try read(store, for: id), original)
        let currentFile = try FileManager.default.attributesOfItem(atPath: file.path)
        XCTAssertEqual(try XCTUnwrap(originalFile[.systemFileNumber] as? NSNumber),
                       currentFile[.systemFileNumber] as? NSNumber)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.folder.path), [id + ".json"])
    }

    func testEachIndependentChangeAndReversionWritesOnce() throws {
        var store = try makeStore()
        let original = card(epoch)
        let changes = [
            card(epoch, id: "test.other"), card(epoch, visible: false), card(epoch, size: "medium"),
            card(epoch, x: -219), card(epoch, y: 65), card(epoch, width: 165), card(epoch, height: 165),
            card(epoch, glass: false), card(epoch, brightness: 0.75), card(epoch, transparency: 0.5),
            card(epoch, smallWidth: 165), card(epoch, glass: nil), card(epoch, brightness: nil),
            card(epoch, transparency: nil), card(epoch, smallWidth: nil)
        ]
        XCTAssertTrue(try store.store(original))
        for change in changes {
            XCTAssertTrue(try store.store(change), String(describing: change))
            XCTAssertEqual(try read(store, for: change.id), change)
            XCTAssertFalse(try store.store(change))
            XCTAssertTrue(try store.store(original))
            XCTAssertEqual(try read(store, for: id), original)
        }
    }

    func testLegacyHeartbeatCanForceAnUpdatedTimestamp() throws {
        var store = try makeStore()
        XCTAssertTrue(try store.store(card(epoch)))
        let next = card(epoch.addingTimeInterval(2))
        XCTAssertTrue(try store.store(next, force: true))
        XCTAssertEqual(try read(store, for: id), next)
        XCTAssertFalse(try store.store(card(epoch.addingTimeInterval(4))))
    }

    func testFailedDirectoryCreationAndFailedReplacementAreRetried() throws {
        var store = try makeStore()
        let fm = FileManager.default
        let original = card(epoch)
        try Data("blocked".utf8).write(to: store.folder)
        XCTAssertThrowsError(try store.store(original))
        XCTAssertNil(store.saved)
        try fm.removeItem(at: store.folder)
        XCTAssertTrue(try store.store(original))

        // Use a directory in place of the JSON file. This also fails when run as an administrator.
        let target = store.folder.appendingPathComponent(id + ".json")
        try fm.removeItem(at: target)
        try fm.createDirectory(at: target, withIntermediateDirectories: false)
        let change = card(epoch, x: 400)
        XCTAssertThrowsError(try store.store(change))
        XCTAssertEqual(store.saved, original)
        try fm.removeItem(at: target)
        XCTAssertTrue(try store.store(change))
        XCTAssertEqual(try read(store, for: id), change)
        XCTAssertFalse(try store.store(change))
    }

    func testEncodingFailureKeepsTheLastGoodFile() throws {
        var store = try makeStore()
        let original = card(epoch)
        XCTAssertTrue(try store.store(original))
        XCTAssertThrowsError(try store.store(card(epoch, brightness: .nan)))
        XCTAssertEqual(store.saved, original)
        XCTAssertEqual(try read(store, for: id), original)
    }

    // Decode directly without starting a notification observer, querying running apps or reading a live folder.
    func testLegacyJSONWithoutAppearanceFields() throws {
        let now = Date(timeIntervalSinceReferenceDate: floor(Date().timeIntervalSinceReferenceDate))
        let json = """
        {"id":"test.fixture.card","updated":\(now.timeIntervalSinceReferenceDate),"visible":true,
         "size":"small","frame":{"x":-220,"y":64,"width":164,"height":164},"extra":42}
        """
        let decoded = ToolboxPresenceCache.decode(Data(json.utf8), id: id, maxAge: 60)
        XCTAssertEqual(decoded, card(now, glass: nil, brightness: nil, transparency: nil, smallWidth: nil))
    }

    func testFreshnessUsesTheCallersLifetimeAndRejectsClockSkew() throws {
        let now = Date()
        let recent = try JSONEncoder().encode(card(now.addingTimeInterval(-15)))
        XCTAssertNotNil(ToolboxPresenceCache.decode(recent, id: id, maxAge: 60))
        XCTAssertNil(ToolboxPresenceCache.decode(recent, id: id, maxAge: 5))
        let future = try JSONEncoder().encode(card(now.addingTimeInterval(120)))
        XCTAssertNil(ToolboxPresenceCache.decode(future, id: id, maxAge: 5))
    }

    func testInvalidWireDataDoesNotEnterCache() throws {
        let now = Date()
        let valid = try JSONEncoder().encode(card(now))
        XCTAssertNotNil(ToolboxPresenceCache.decode(valid, id: id, maxAge: 60))
        XCTAssertNil(ToolboxPresenceCache.decode(valid, id: "test.other", maxAge: 60))
        for invalid in [card(now, size: "extra"), card(now, width: 99), card(now, height: 1001),
                        card(now, x: 100000), card(now, y: -100000)] {
            let data = try JSONEncoder().encode(invalid)
            XCTAssertNil(ToolboxPresenceCache.decode(data, id: id, maxAge: 60))
        }
        // Trailing whitespace is legal JSON. Only the wire size cap should exclude this payload.
        let oversized = valid + Data(repeating: 32, count: 8192 - valid.count)
        XCTAssertNoThrow(try JSONDecoder().decode(CardPresence.self, from: oversized))
        for bad in [Data(), Data("{".utf8), Data("{}".utf8), oversized] {
            XCTAssertNil(ToolboxPresenceCache.decode(bad, id: id, maxAge: 60))
        }
    }
}
