import Foundation
import AppKit

final class ReactionStub: URLProtocol {
    static var requests: [URLRequest] = []
    static var fail = false
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.requests.append(request)
        let status = Self.fail ? 503 : 200
        let payload: String
        if request.url?.path == "/api/nudge" {
            payload = request.httpMethod == "POST"
                ? "{\"count\":5856}"
                : "{\"cycle\":\"2129336314948681895\",\"count\":5855,\"since\":\"2026-12-05T22:05:13Z\"}"
        } else {
            payload = "{\"cycle_id\":\"test\",\"since\":null,\"count\":1}"
        }
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(payload.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private func readBody(_ r: URLRequest) -> Data {
    if let data = r.httpBody { return data }
    let stream = r.httpBodyStream!
    stream.open()
    var data = Data(), buf = [UInt8](repeating: 0, count: 1024)
    while stream.hasBytesAvailable {
        let n = stream.read(&buf, maxLength: buf.count)
        if n <= 0 { break }
        data.append(contentsOf: buf.prefix(n))
    }
    stream.close()
    return data
}

@main struct Tests {
    #if UNIFIED_DESK
    // Drive the demo's 100 ms pulse even when the test executable has no NSApplication.
    @MainActor private static func runPulse() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
    }

    @MainActor private static func checkHeartToggles(_ source: LiveReactions) async throws {
        precondition(source.isDemo)
        let motion = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        source.configure(visible: true, local: true, remote: false)
        source.thank()
        precondition(!source.connected && source.realtimePaused && source.hearts.count == (motion ? 1 : 0))
        source.configure(visible: true, local: false, remote: false)
        precondition(source.hearts.isEmpty)
        let previous = source.count
        source.thank()
        precondition(source.hearts.isEmpty && source.count == (previous ?? 0) + 1)

        source.configure(visible: true, local: false, remote: true)
        precondition(source.connected && !source.realtimePaused)
        source.thank()
        precondition(source.hearts.isEmpty)
        runPulse()
        try await Task.sleep(for: .milliseconds(30))
        precondition(source.hearts.count == (motion ? 1 : 0))
        source.configure(visible: true, local: true, remote: false)
        precondition(!source.connected && source.hearts.isEmpty)

        source.configure(visible: true, local: true, remote: true)
        source.thank()
        precondition(source.connected && source.hearts.count == (motion ? 1 : 0))
        runPulse()
        try await Task.sleep(for: .milliseconds(30))
        precondition(source.hearts.count == (motion ? 2 : 0))
        precondition(source.hearts.allSatisfy { $0.platform == source.platform })
        source.configure(visible: false, local: true, remote: true)
        precondition(!source.connected && source.hearts.isEmpty)

        // Hide before the next pulse. No pending demo heart may fire afterwards.
        source.configure(visible: true, local: true, remote: true)
        source.configure(visible: false, local: true, remote: true)
        runPulse()
        try await Task.sleep(for: .milliseconds(30))
        precondition(!source.connected && source.hearts.isEmpty && ReactionStub.requests.isEmpty)
    }
    #endif

    @MainActor static func main() async throws {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [ReactionStub.self]

        // 1. Demo mode sends zero requests (Codex & Antigravity)
        let demo = LiveReactions(platform: .codex, demo: true, session: URLSession(configuration: c))
        demo.setActive(true); let initial = demo.count; demo.thank()
        try await Task.sleep(for: .milliseconds(30))
        precondition(demo.count == (initial ?? 0) + 1 && ReactionStub.requests.isEmpty && !demo.sending)
        demo.setActive(false)

        let agDemo = LiveReactions(platform: .antigravity, demo: true, session: URLSession(configuration: c))
        agDemo.setActive(true); let agInitial = agDemo.count; agDemo.thank()
        try await Task.sleep(for: .milliseconds(30))
        precondition(agDemo.count == (agInitial ?? 0) + 1 && ReactionStub.requests.isEmpty && !agDemo.sending)
        agDemo.setActive(false)

        // The low-power default stops either listener until explicitly enabled.
        for source in [demo, agDemo] {
            source.setWatching(true, paused: false)
            precondition(source.connected && !source.realtimePaused)
            source.setWatching(true, paused: true)
            precondition(!source.connected && source.realtimePaused)
            source.setWatching(false, paused: false)
            precondition(!source.connected && !source.realtimePaused)
            #if UNIFIED_DESK
            try await checkHeartToggles(source)
            #endif
        }

        // 2. Codex POST /api/reset-requests
        let feed = LiveReactions(platform: .codex, session: URLSession(configuration: c))
        #if UNIFIED_DESK
        feed.configure(visible: true, local: false, remote: false)
        #else
        feed.setWatching(true, paused: true)
        #endif
        try await Task.sleep(for: .milliseconds(30))
        precondition(ReactionStub.requests.isEmpty && !feed.connected)
        feed.thank(); feed.thank()
        for _ in 0..<100 { if !feed.sending { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(!feed.sending && !feed.sendError && ReactionStub.requests.count == 1)
        precondition(feed.hearts.isEmpty && !feed.connected)
        let r = ReactionStub.requests[0]
        precondition(r.httpMethod == "POST" && r.url?.absoluteString == "https://codex-resets.com/api/reset-requests")
        precondition(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let o = try JSONSerialization.jsonObject(with: readBody(r)) as! [String: Any]
        precondition(o["n"] as? Int == 1 && UUID(uuidString: o["request_id"] as! String) != nil)
        ReactionStub.fail = true; feed.thank()
        for _ in 0..<100 { if !feed.sending { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(feed.sendError && ReactionStub.requests.count == 2)
        try await Task.sleep(for: .milliseconds(50)); precondition(ReactionStub.requests.count == 2)

        // 3. Antigravity GET + POST /api/nudge
        ReactionStub.fail = false
        ReactionStub.requests = []
        let agFeed = LiveReactions(platform: .antigravity, session: URLSession(configuration: c))
        #if UNIFIED_DESK
        agFeed.configure(visible: true, local: false, remote: false)
        #else
        agFeed.setWatching(true, paused: true)
        #endif
        try await Task.sleep(for: .milliseconds(30))
        precondition(ReactionStub.requests.isEmpty && !agFeed.connected)
        agFeed.thank(); agFeed.thank()
        for _ in 0..<100 { if !agFeed.sending { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(!agFeed.sending && !agFeed.sendError && ReactionStub.requests.count == 2)
        precondition(agFeed.hearts.isEmpty && !agFeed.connected)
        let getReq = ReactionStub.requests[0], postReq = ReactionStub.requests[1]
        precondition(getReq.httpMethod == "GET" && getReq.url?.absoluteString == "https://resetgemini.com/api/nudge")
        precondition(postReq.httpMethod == "POST" && postReq.url?.absoluteString == "https://resetgemini.com/api/nudge")
        let postObj = try JSONSerialization.jsonObject(with: readBody(postReq)) as! [String: Any]
        precondition(postObj["cycle"] as? String == "2129336314948681895" && postObj["n"] as? Int == 1)
        precondition(agFeed.count == 5856)

        // An explicitly requested nudge in lightweight mode rechecks the
        // active cycle, without trusting an old cached counter.
        agFeed.thank()
        for _ in 0..<100 { if !agFeed.sending { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(!agFeed.sendError && ReactionStub.requests.map(\.httpMethod) == ["GET", "POST", "GET", "POST"])
        agFeed.setWatching(false, paused: false)
        ReactionStub.fail = true
        agFeed.thank()
        for _ in 0..<100 { if !agFeed.sending { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(agFeed.sendError && ReactionStub.requests.count == 5)

        #if UNIFIED_DESK
        print("PASS: both platforms support independent local and remote hearts, hiding cancels pending pulses, both off still permits a manual reaction")
        #endif
        print("PASS: lightweight defaults pause both listeners and permit manual reactions; demo sends zero requests; Codex & Antigravity request format, in-flight duplicate guard, response, failure without retry; no network writes")
    }
}
