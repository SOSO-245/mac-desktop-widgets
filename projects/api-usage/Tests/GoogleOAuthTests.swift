import Foundation

/// Intercept every URL request in the test session. No browser, keychain or real API.
private final class OAuthStub: URLProtocol {
    static var reply = (200, "")
    static var lastURL: URL?
    static var method = ""
    static var body = ""
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lastURL = request.url
        Self.method = request.httpMethod ?? ""
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var bytes = [UInt8](repeating: 0, count: 2048)
            while stream.hasBytesAvailable {
                let count = stream.read(&bytes, maxLength: bytes.count)
                if count <= 0 { break }
                body.append(contentsOf: bytes.prefix(count))
            }
        }
        Self.body = String(decoding: body, as: UTF8.self)
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.reply.0, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.reply.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@main struct GoogleOAuthTests {
    static func main() async throws {
        var checks = 0
        func check(_ ok: Bool, _ label: String) { precondition(ok, label); checks += 1 }
        typealias O = GoogleOAuth
        let data = Data(#"{"installed":{"client_id":"123-example.apps.googleusercontent.com","client_secret":"sample+&/=","token_uri":"https://example.invalid/token","auth_uri":"https://example.invalid/auth"}}"#.utf8)
        let client = try O.Client.load(data)
        check(client.client_id == "123-example.apps.googleusercontent.com", "desktop client")
        for value in [#"{"web":{"client_id":"123.apps.googleusercontent.com"}}"#,
                      #"{"installed":{"client_id":"https://example.invalid"}}"#,
                      #"{"installed":{"client_id":"xyz.apps.googleusercontent.com#fragment"}}"#,
                      #"{"installed":{"client_id":"x.apps.googleusercontent.com","client_secret":"bad\r\n"}}"#,
                      #"{"api_key":"example"}"#, ""] {
            check((try? O.Client.load(Data(value.utf8))) == nil, "reject invalid OAuth files")
        }
        check((try? O.Client.load(data + Data(repeating: 32, count: 65_536))) == nil, "size limit")
        let state = O.random()
        check(state.count == 43 && state != O.random(), "random state")
        let redirect = "http://127.0.0.1:54321"
        // RFC 7636 Appendix B public PKCE test vector.
        let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
        let auth = O.authorizationURL(clientID: client.client_id, redirect: redirect, state: state, verifier: verifier)
        let query = Dictionary(uniqueKeysWithValues: URLComponents(url: auth, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value ?? "") })
        check(auth.scheme == "https" && auth.host == "accounts.google.com" && auth.path == "/o/oauth2/v2/auth", "fixed browser endpoint")
        check(query["code_challenge"] == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM" && query["code_challenge_method"] == "S256", "PKCE")
        check(query["redirect_uri"] == redirect && query["state"] == state, "callback and state")
        check(query["scope"] == "https://www.googleapis.com/auth/monitoring.read", "read only")
        check(query["access_type"] == "offline" && query["response_type"] == "code", "offline")
        check(!auth.absoluteString.contains(verifier) && !auth.absoluteString.contains("sample"), "no verifier or secret in browser URL")

        func callback(_ query: String, host: String = "127.0.0.1:54321", path: String = "/", method: String = "GET") -> Result<String, APIProblem>? {
            O.callback("\(method) \(path)?\(query) HTTP/1.1\r\nHost: \(host)\r\n\r\n", port: 54321, state: state)
        }
        let good = "state=\(state)&code=4%2Fsample%2Bcode&iss=https%3A%2F%2Faccounts.google.com"
        check((try? callback(good)?.get()) == "4/sample+code", "authorization code decoding")
        for bad in ["code=x", "state=x&code=y", good + "&code=doubled", good + "&state=x", good + "&error=denied",
                    "state=\(state)&code=%0A", "state=\(state)&code=x&iss=https://example.invalid", "state=\(state)&code="] {
            check(callback(bad) == nil, "reject bad callback")
        }
        check(callback(good, host: "127.0.0.1:54320") == nil, "port")
        check(callback(good, host: "example.invalid") == nil, "host")
        check(callback(good, host: "127.0.0.1:54321\r\nHost: example.invalid") == nil, "duplicate host")
        check(callback(good, path: "/external") == nil, "path")
        check(callback(good, method: "POST") == nil, "method")
        if case .failure(let error) = callback("state=\(state)&error=access_denied") {
            check(error.message == O.cancelled.message, "user denied permission")
        } else { fatalError("denied consent") }

        func send(_ status: Int, _ json: String, grant: String = "refresh_token") async throws -> O.Tokens {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [OAuthStub.self]
            OAuthStub.reply = (status, json)
            return try await O.exchange(client: client, fields: ["grant_type": grant, "refresh_token": "mock+&/="], config: config)
        }
        let tokens = try await send(200, #"{"access_token":"example","token_type":"Bearer","scope":"https://www.googleapis.com/auth/monitoring.read"}"#)
        check(tokens.access_token == "example", "mock refresh")
        check(OAuthStub.lastURL?.absoluteString == "https://oauth2.googleapis.com/token" && OAuthStub.method == "POST", "pinned token endpoint")
        check(OAuthStub.body.contains("refresh_token=mock%2B%26%2F%3D") && OAuthStub.body.contains("client_secret=sample%2B%26%2F%3D"), "form escaping")
        for (status, body) in [(302, "{}"), (400, #"{"error":"sensitive"}"#), (403, "{}"), (503, "{}"),
                              (200, #"{"token_type":"Bearer","access_token":"sensitive","scope":"cloud-platform"}"#),
                              (200, #"{"token_type":"Bearer","access_token":"sensitive\r\n"}"#), (200, "{}")] {
            do { _ = try await send(status, body); fatalError("accepted invalid response") }
            catch let error as APIProblem { check(!error.message.contains("sensitive"), "redacted errors") }
        }
        let failures: [(Int, String, APIProblem.GoogleBlock?)] = [
            (400, "invalid_grant", .grant), (401, "invalid_client", .client),
            (400, "deleted_client", .client), (403, "access_denied", .permission),
            (403, "admin_policy_enforced", .permission), (400, "invalid_scope", .permission),
            (400, "unknown", nil), (503, "invalid_grant", nil), (429, "invalid_grant", nil)
        ]
        for (status, code, expected) in failures {
            let body = #"{"error":"\#(code)","error_description":"sensitive"}"#
            do { _ = try await send(status, body); fatalError("unexpected success") }
            catch let error as APIProblem {
                check(error.googleBlock == expected && !error.message.contains("sensitive"), code)
            }
        }
        do {
            _ = try await send(400, #"{"error":"invalid_grant"}"#, grant: "authorization_code")
            fatalError("invalid code accepted")
        } catch let error as APIProblem {
            check(error.googleBlock == nil && error.message.contains("授权码"), "expired code is not a revoked refresh token")
        }
        print("PASS: \(checks) isolated Google OAuth checks")
    }
}
