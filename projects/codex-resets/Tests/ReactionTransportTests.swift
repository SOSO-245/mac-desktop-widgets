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

        // In low-power mode a visible panel never starts a listener, and switching
        // from standard mode stops either platform immediately (offline demo).
        for source in [demo, agDemo] {
            source.setWatching(true, lightweight: false)
            precondition(source.connected && !source.realtimePaused)
            source.setWatching(true, lightweight: true)
            precondition(!source.connected && source.realtimePaused)
            source.setWatching(false, lightweight: false)
            precondition(!source.connected && !source.realtimePaused)
        }

        // 2. Codex POST /api/reset-requests
        let feed = LiveReactions(platform: .codex, session: URLSession(configuration: c))
        feed.setWatching(true, lightweight: true)
        try await Task.sleep(for: .milliseconds(30))
        precondition(ReactionStub.requests.isEmpty && !feed.connected)
        feed.thank(); feed.thank()
        for _ in 0..<100 { if !feed.sending { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(!feed.sending && !feed.sendError && ReactionStub.requests.count == 1)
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
        agFeed.setWatching(true, lightweight: true)
        try await Task.sleep(for: .milliseconds(30))
        precondition(ReactionStub.requests.isEmpty && !agFeed.connected)
        agFeed.thank(); agFeed.thank()
        for _ in 0..<100 { if !agFeed.sending { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(!agFeed.sending && !agFeed.sendError && ReactionStub.requests.count == 2)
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
        agFeed.setWatching(false, lightweight: false)
        ReactionStub.fail = true
        agFeed.thank()
        for _ in 0..<100 { if !agFeed.sending { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(agFeed.sendError && ReactionStub.requests.count == 5)

        print("PASS: lightweight pauses both listeners and permits manual reactions; demo sends zero requests; Codex & Antigravity request format, in-flight duplicate guard, response, failure without retry; no network writes")
    }
}
