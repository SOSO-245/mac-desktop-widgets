import Foundation
import CoreFoundation

/// `/traffic` reports bytes per second for traffic handled by the Clash core.
/// It is not a subscription billing counter, and may include DIRECT traffic.
struct TrafficSample {
    let uploadBps: Double
    let downloadBps: Double

    static func decode(_ data: Data) -> TrafficSample? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let up = finiteNumber(object["up"]),
              let down = finiteNumber(object["down"]) else { return nil }
        return TrafficSample(uploadBps: up, downloadBps: down)
    }

    private static func finiteNumber(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue >= 0 else { return nil }
        return number.doubleValue
    }
}

/// The controller includes an unbounded metadata dictionary per connection.
/// Neither rates nor counters need it. Decode just the values used for deltas.
private struct ConnectionFrame: Decodable {
    struct Row: Decodable {
        let id: String
        let upload: Double
        let download: Double
        let chains: [String]
        let start: String?

        enum Keys: String, CodingKey { case id, upload, download, chains, start }

        init(from decoder: Decoder) throws {
            // A non-object makes the whole frame invalid. A malformed field in
            // an object invalidates proxy rates only, not the global counters.
            let values = try decoder.container(keyedBy: Keys.self)
            id = (try? values.decode(String.self, forKey: .id)) ?? ""
            upload = (try? values.decode(Double.self, forKey: .upload)) ?? -1
            download = (try? values.decode(Double.self, forKey: .download)) ?? -1
            chains = (try? values.decode([String].self, forKey: .chains)) ?? []
            start = try? values.decodeIfPresent(String.self, forKey: .start)
        }
    }

    private enum Keys: String, CodingKey { case connections, uploadTotal, downloadTotal }
    let uploadTotal: Double?
    let downloadTotal: Double?
    let count: Int
    let rows: [Row]?

    init(from decoder: Decoder) throws {
        let root = try decoder.container(keyedBy: Keys.self)
        uploadTotal = try? root.decodeIfPresent(Double.self, forKey: .uploadTotal)
        downloadTotal = try? root.decodeIfPresent(Double.self, forKey: .downloadTotal)
        // Mihomo emits null for idle streams. A missing field is not idle.
        if try root.decodeNil(forKey: .connections) {
            rows = []
            count = 0
            return
        }
        var list = try root.nestedUnkeyedContainer(forKey: .connections)
        if let size = list.count, size > 100_000 {
            // Preserve counts and totals but never build an oversized baseline.
            count = try Self.countObjects(&list)
            rows = nil
            return
        }
        var decoded = [Row]()
        decoded.reserveCapacity(list.count ?? 0)
        while !list.isAtEnd {
            decoded.append(try list.decode(Row.self))
        }
        count = decoded.count
        rows = decoded
    }

    private static func countObjects(_ list: inout UnkeyedDecodingContainer) throws -> Int {
        while !list.isAtEnd { _ = try list.nestedContainer(keyedBy: Row.Keys.self) }
        return list.currentIndex
    }

    /// Standard mode also polls HTTP. Validate object shape without decoding
    /// any individual fields. HTTP null means no usable count, unlike WebSocket.
    struct CountOnly: Decodable {
        let count: Int
        init(from decoder: Decoder) throws {
            let root = try decoder.container(keyedBy: Keys.self)
            var list = try root.nestedUnkeyedContainer(forKey: .connections)
            count = try ConnectionFrame.countObjects(&list)
        }
    }
}

extension ConnectionMetrics {
    static func countResponse(_ data: Data?) -> Int? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ConnectionFrame.CountOnly.self, from: data).count
    }
}

/// Difference each live connection, never difference the sum of a changing list.
/// Short-lived connections between snapshots cannot be observed by this API.
struct ProxyTrafficSampler {
    private struct Counter {
        let up: Double
        let down: Double
        let chains: [String]
    }
    // Immutable format styles safely share their configuration across frames.
    // Mihomo can send RFC 3339 with or without a fractional part.
    private static let seconds = Date.ISO8601FormatStyle()
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    private static func parseDate(_ value: String) -> Date? {
        try? (value.contains(".") ? fractional : seconds).parse(value)
    }

    private var previous: [String: Counter] = [:]
    private var previousTime: TimeInterval?
    private var previousDate: Date?

    mutating func sample(_ data: Data, proxyTypes: [String: String],
                         time: TimeInterval = ProcessInfo.processInfo.systemUptime,
                         date: Date = Date()) -> TrafficSample? {
        guard let frame = try? JSONDecoder().decode(ConnectionFrame.self, from: data)
        else { self = Self(); return nil }
        return sample(frame.rows, proxyTypes: proxyTypes, time: time, date: date)
    }

    fileprivate mutating func sample(_ rows: [ConnectionFrame.Row]?, proxyTypes: [String: String],
                                     time: TimeInterval, date: Date, maximumGap: TimeInterval = 5) -> TrafficSample? {
        guard let rows, rows.count <= 100_000 else { self = Self(); return nil }
        var current: [String: Counter] = [:]
        current.reserveCapacity(rows.count)
        let elapsed = time - (previousTime ?? time)
        let comparable = time.isFinite && elapsed > 0 && elapsed <= maximumGap
        var up = 0.0, down = 0.0
        var reset = false
        for row in rows {
            let id = row.id
            guard !id.isEmpty, !row.chains.isEmpty,
                  row.upload.isFinite, row.upload >= 0, row.download.isFinite, row.download >= 0,
                  current.updateValue(Counter(up: row.upload, down: row.download, chains: row.chains), forKey: id) == nil
            else { self = Self(); return nil }
            guard comparable, !reset, Self.isProxy(row.chains, types: proxyTypes) else { continue }
            if let old = previous[id] {
                guard row.chains == old.chains else { continue }
                if row.upload < old.up || row.download < old.down {
                    // Keep building the full new baseline after a counter reset.
                    reset = true
                    continue
                }
                up += row.upload - old.up
                down += row.download - old.down
            } else if let oldDate = previousDate, let value = row.start,
                      let start = Self.parseDate(value), start >= oldDate, start <= date {
                up += row.upload
                down += row.download
            }
        }
        previous = current
        previousTime = time
        previousDate = date
        guard comparable, !reset, up.isFinite, down.isFinite else { return nil }
        let rate = TrafficSample(uploadBps: up / elapsed, downloadBps: down / elapsed)
        return rate.uploadBps.isFinite && rate.downloadBps.isFinite ? rate : nil
    }

    static func isProxy(_ chains: [String], types: [String: String]) -> Bool {
        // Mihomo lists the actual outbound first, followed by policy groups.
        guard let leaf = chains.first, !leaf.isEmpty else { return false }
        let excluded = ["direct", "reject", "reject-drop", "compatible", "pass"]
        return !excluded.contains(leaf.lowercased()) && !excluded.contains((types[leaf] ?? "").lowercased())
    }
}


/// Keep the gate local to this WebSocket so a replacement stream always has a fresh baseline.
struct TrafficCadence {
    let lightweight: Bool
    var intervalMS: Int { lightweight ? 3000 : 1000 }
    var maximumGap: TimeInterval { lightweight ? 10 : 5 }
    private var lastAccepted: TimeInterval?

    init(lightweight: Bool) { self.lightweight = lightweight }

    mutating func accepts(_ time: TimeInterval) -> Bool {
        // Some controllers ignore interval. Drop early frames before UTF-8 conversion and JSON decoding.
        if lightweight, let lastAccepted, time >= lastAccepted, time - lastAccepted < 2.7 { return false }
        lastAccepted = time
        return true
    }
}

/// Global counters include closed connections. Do not sum changing live totals.
struct DualTrafficSampler {
    private(set) var connectionCount: Int?
    private var proxySampler = ProxyTrafficSampler()
    private var previous: (time: Double, up: Double, down: Double)?

    mutating func sample(_ data: Data, proxyTypes: [String: String],
                         time: Double = ProcessInfo.processInfo.systemUptime, date: Date = Date(),
                         maximumGap: TimeInterval = 5) -> TrafficPairPoint? {
        guard time.isFinite, let frame = try? JSONDecoder().decode(ConnectionFrame.self, from: data)
        else { self = Self(); return nil }
        connectionCount = frame.count
        let proxy = proxySampler.sample(frame.rows, proxyTypes: proxyTypes, time: time,
                                        date: date, maximumGap: maximumGap)
        var up: Double?, down: Double?
        if let u = frame.uploadTotal, u.isFinite, u >= 0,
           let d = frame.downloadTotal, d.isFinite, d >= 0 {
            if let old = previous, time > old.time, time - old.time <= maximumGap, u >= old.up, d >= old.down {
                let a = (u - old.up) / (time - old.time), b = (d - old.down) / (time - old.time)
                if a.isFinite, b.isFinite { up = a; down = b }
            }
            previous = (time, u, d)
        } else { previous = nil }
        return TrafficPairPoint(allDown: down, allUp: up, proxyDown: proxy?.downloadBps, proxyUp: proxy?.uploadBps)
    }
}
