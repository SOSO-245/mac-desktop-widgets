import Foundation
import Security

/// Intercept every URL request in the test session. No browser, keychain or real API.
private final class ServiceTokenStub: URLProtocol {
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

@main struct GoogleServiceAccountTests {
    static func main() async throws {
        typealias Account = GoogleServiceAccount
        typealias Stub = ServiceTokenStub
        var checks = 0
        func check(_ ok: Bool, _ label: String) { precondition(ok, label); checks += 1 }
        // Temporary RSA key in memory. No real credential or external tool is used.
        let attrs: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048]
        let key = SecKeyCreateRandomKey(attrs as CFDictionary, nil)!
        let pkcs1 = SecKeyCopyExternalRepresentation(key, nil)! as Data
        func field(_ tag: UInt8, _ data: Data) -> Data {
            Data([tag, 0x82, UInt8(data.count / 256), UInt8(data.count % 256)]) + data
        }
        let rsa = Data([2, 1, 0, 48, 13, 6, 9, 42, 134, 72, 134, 247, 13, 1, 1, 1, 5, 0])
        let pkcs8 = field(0x30, rsa + field(0x04, pkcs1))
        let keyLabel = "PRIVATE KEY"
        func pem(_ bytes: Data) -> String {
            "-----BEGIN \(keyLabel)-----\n" + bytes.base64EncodedString(options: .lineLength64Characters)
                + "\n-----END \(keyLabel)-----\n"
        }
        let email = "monitor@sample-project.iam.gserviceaccount.com"
        let id = String(repeating: "f", count: 40)
        var file = [
            "type": "service_account", "project_id": "sample-project", "client_email": email,
            "private_key_id": id, "private_key": pem(pkcs8), "token_uri": "https://example.invalid/token",
            "subject": "not-an-impersonation-request", "scope": "cloud-platform"
        ]
        func load(_ overrides: [String: String]) throws -> Account {
            try Account.load(JSONEncoder().encode(file.merging(overrides) { _, value in value }))
        }
        let account = try load([:])
        check(account.clientEmail == email && account.projectID == "sample-project", "metadata")
        check(!String(describing: account).contains("PRIVATE KEY"), "private key redacted")
        let saved = try JSONEncoder().encode(account)
        let restored = try JSONDecoder().decode(Account.self, from: saved)
        let keys = try JSONDecoder().decode([String: String].self, from: saved).keys
        check(Set(keys) == ["type", "private_key", "private_key_id", "project_id", "client_email"], "keychain stores only required fields")
        check(restored.clientEmail == email && restored.projectID == account.projectID, "keychain round trip")
        for (name, value) in [
            ("type", "authorized_user"), ("project_id", "not valid"), ("client_email", "invalid@example.com"),
            ("client_email", email + "\r\n"), ("private_key_id", "bad"), ("private_key", ""),
            ("private_key", "-----BEGIN \(keyLabel)-----\nbad!\n-----END \(keyLabel)-----"),
            ("private_key", pem(pkcs1)), ("private_key", pem(pkcs8 + Data([0]))),
            ("private_key", pem(Data(pkcs8.dropLast()))), ("private_key", pem(Data([48, 0x80, 0]))),
            ("private_key", pem(field(48, rsa + field(4, Data([0])))))
        ] {
            check((try? load([name: value])) == nil, "reject invalid " + name)
        }
        var otherAlgorithm = pkcs8
        otherAlgorithm[19] ^= 1
        check((try? load(["private_key": pem(otherAlgorithm)])) == nil, "wrong algorithm")
        check((try? load(["unknown": String(repeating: "X", count: 65_536)])) == nil, "input limit")
        check((try? Account.load(Data(#"{"installed":{"client_id":"desktop"}}"#.utf8))) == nil, "no desktop client")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func send(_ item: Account, _ status: Int, _ body: String) async throws -> String {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [Stub.self]
            Stub.reply = (status, body)
            return try await item.exchange(config: config, now: now)
        }
        let success = #"{"access_token":"sample","token_type":"Bearer","scope":"https://www.googleapis.com/auth/monitoring.read","expires_in":3599}"#
        check(try await send(restored, 200, success) == "sample", "token issued")
        check(Stub.lastURL?.absoluteString == "https://oauth2.googleapis.com/token" && Stub.method == "POST", "pinned endpoint")
        func decode(_ part: String) -> Data {
            let base = part.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
            return Data(base64Encoded: base + String(repeating: "=", count: (4 - base.count % 4) % 4))!
        }
        func assertion() -> [String] {
            let fields = URLComponents(string: "?" + Stub.body)!.queryItems!
            check(fields.count == 2 && fields[0].name == "grant_type" &&
                  fields[0].value == "urn:ietf:params:oauth:grant-type:jwt-bearer" && fields[1].name == "assertion", "JWT grant")
            let parts = fields[1].value!.components(separatedBy: ".")
            check(parts.count == 3 && parts.allSatisfy { $0.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil }, "base64url")
            let input = Data(parts.prefix(2).joined(separator: ".").utf8)
            check(SecKeyVerifySignature(SecKeyCopyPublicKey(key)!, .rsaSignatureMessagePKCS1v15SHA256,
                                        input as CFData, decode(parts[2]) as CFData, nil), "RS256 signature")
            return parts
        }
        let jwt = assertion()
        let header = try JSONDecoder().decode([String: String].self, from: decode(jwt[0]))
        check(header == ["alg": "RS256", "typ": "JWT", "kid": id], "JWT header")
        let claims = try JSONSerialization.jsonObject(with: decode(jwt[1])) as! [String: Any]
        check(Set(claims.keys) == ["iss", "aud", "scope", "iat", "exp"], "no additional claims or impersonation")
        check(claims["scope"] as? String == "https://www.googleapis.com/auth/monitoring.read", "read only")
        check(claims["iss"] as? String == email && claims["aud"] as? String == "https://oauth2.googleapis.com/token", "issuer and audience")
        check(claims["iat"] as? Int == 1_800_000_000 && claims["exp"] as? Int == 1_800_000_300, "short assertion lifetime")
        file["private_key_id"] = nil
        check(try await send(load([:]), 200, #"{"access_token":"sample","token_type":"bearer"}"#) == "sample", "optional scope and key ID")
        check(try JSONDecoder().decode([String: String].self, from: decode(assertion()[0]))["kid"] == nil, "no blank kid")
        for (status, body) in [
            (302, "{}"), (400, #"{"error":"sensitive"}"#), (403, "{}"), (503, "{}"),
            (200, #"{"access_token":"sensitive","token_type":"Bearer","scope":"cloud-platform"}"#),
            (200, #"{"access_token":"sensitive","token_type":"Basic"}"#),
            (200, #"{"access_token":"sensitive\r","token_type":"Bearer"}"#),
            (200, "{}"), (200, success + String(repeating: " ", count: 65_536))
        ] {
            do { _ = try await send(restored, status, body); fatalError("accepted bad token") }
            catch let error as APIProblem {
                check(!error.message.contains("sensitive") && !error.message.contains(email), "redact token errors")
            }
        }
        print("PASS: \(checks) isolated service account checks, ephemeral RSA signature verified")
    }
}
