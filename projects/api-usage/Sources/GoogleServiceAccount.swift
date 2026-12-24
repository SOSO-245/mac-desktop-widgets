import Foundation
import Security

/// Persist only in this app's keychain, never in the trend / balance cache.
/// https://developers.google.com/identity/protocols/oauth2/service-account
struct GoogleServiceAccount: Codable, CustomStringConvertible {
    let projectID: String
    let clientEmail: String
    private let type: String
    private let privateKeyID: String?
    private let privateKey: String
    var description: String { "GoogleServiceAccount(已隐藏)" }

    private enum CodingKeys: String, CodingKey {
        case type
        case projectID = "project_id", clientEmail = "client_email"
        case privateKeyID = "private_key_id", privateKey = "private_key"
    }

    static func load(_ data: Data) throws -> Self {
        guard data.count <= 65_536, let value = try? JSONDecoder().decode(Self.self, from: data) else {
            throw APIProblem(message: "请选择 Google Cloud 服务账号的 JSON 密钥文件")
        }
        _ = try value.signingKey()
        return value
    }

    private func signingKey() throws -> SecKey {
        guard type == "service_account",
              projectID.range(of: #"\A[a-z][a-z0-9-]{4,28}[a-z0-9]\z"#, options: .regularExpression) != nil,
              clientEmail.range(of: #"\A[a-z0-9][a-z0-9._-]{0,125}@[a-z0-9][a-z0-9.-]{0,124}\.gserviceaccount\.com\z"#, options: .regularExpression) != nil,
              privateKeyID.map({ $0.range(of: #"\A[a-fA-F0-9]{40}\z"#, options: .regularExpression) != nil }) ?? true else {
            throw APIProblem(message: "服务账号类型、项目 ID、账号邮箱或密钥 ID 无效")
        }
        let attributes: [CFString: Any] = [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate]
        guard let der = Self.rsaDER(privateKey),
              let key = SecKeyCreateWithData(der as CFData, attributes as CFDictionary, nil),
              SecKeyGetBlockSize(key) >= 256,
              SecKeyIsAlgorithmSupported(key, .sign, .rsaSignatureMessagePKCS1v15SHA256) else {
            throw APIProblem(message: "服务账号密钥无效，请使用 Google Cloud 下载的 RSA JSON 密钥")
        }
        return key
    }

    // Google exports unencrypted PKCS#8. SecKeyCreateWithData needs the inner PKCS#1 key.
    private static func rsaDER(_ pem: String) -> Data? {
        guard pem.utf8.count <= 16_384 else { return nil }
        let lines = pem.split(whereSeparator: \.isNewline)
        let pkcs8Label = "PRIVATE KEY"
        guard lines.count > 2, lines.first == "-----BEGIN \(pkcs8Label)-----",
              lines.last == "-----END \(pkcs8Label)-----",
              let der = Data(base64Encoded: lines.dropFirst().dropLast().joined()) else { return nil }

        // Both containers terminate at the end of this DER sequence. Reject trailing bytes,
        // indefinite lengths, non-RSA algorithm identifiers and alternative key formats.
        var bytes = der[...]
        func open(_ tag: UInt8) -> Bool {
            guard bytes.popFirst() == tag, let first = bytes.popFirst() else { return false }
            var length = Int(first)
            if first >= 128 {
                guard first == 0x81 || first == 0x82 else { return false }
                length = 0
                for _ in 0..<Int(first - 128) {
                    guard let b = bytes.popFirst() else { return false }
                    length = (length << 8) | Int(b)
                }
                guard length >= (first == 0x81 ? 128 : 256) else { return false }
            }
            return length == bytes.count
        }
        let rsaHeader: [UInt8] = [2, 1, 0, 48, 13, 6, 9, 42, 134, 72, 134, 247, 13, 1, 1, 1, 5, 0]
        guard open(0x30), bytes.starts(with: rsaHeader) else { return nil }
        bytes = bytes.dropFirst(rsaHeader.count)
        guard open(0x04), bytes.first == 0x30 else { return nil }
        return Data(bytes)
    }

    private func assertion(now: Date) throws -> String {
        let key = try signingKey()
        var header = ["alg": "RS256", "typ": "JWT"]
        header["kid"] = privateKeyID
        let issued = Int(now.timeIntervalSince1970)
        let claims: [String: Any] = [
            "iss": clientEmail, "scope": GoogleOAuth.scope, "aud": GoogleOAuth.tokenURL.absoluteString,
            "iat": issued, "exp": issued + 300
        ]
        func part(_ fields: [String: Any]) throws -> String {
            GoogleOAuth.base64URL(try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]))
        }
        let input = try part(header) + "." + part(claims)
        guard let signature = SecKeyCreateSignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                                     Data(input.utf8) as CFData, nil) else {
            throw APIProblem(message: "无法签署 Google 服务账号请求，请重新选择密钥")
        }
        return input + "." + GoogleOAuth.base64URL(signature as Data)
    }

    func accessToken() async throws -> String {
        try await exchange(config: .ephemeral, now: Date())
    }

    // Testing supplies URLProtocol stubs. No URL, scope or delegated user comes from the JSON.
    func exchange(config: URLSessionConfiguration, now: Date) async throws -> String {
        try Task.checkCancellation()
        let jwt = try assertion(now: now)
        var request = URLRequest(url: GoogleOAuth.tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("grant_type=urn%3Aietf%3Aparams%3Aoauth%3Agrant-type%3Ajwt-bearer&assertion=\(jwt)".utf8)
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch {
            try Task.checkCancellation()
            throw APIProblem(message: "无法连接 Google 服务账号授权接口，请检查网络")
        }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, http.url == GoogleOAuth.tokenURL else {
            throw APIProblem(message: "Google 服务账号授权响应地址无效")
        }
        switch http.statusCode {
        case 200: break
        case 300...399: throw APIProblem(message: "已拒绝 Google 服务账号授权接口重定向")
        case 400, 401, 403:
            struct Failure: Decodable { let error: String }
            let code = data.count <= 65_536 ? (try? JSONDecoder().decode(Failure.self, from: data))?.error : nil
            let blocked = ["invalid_grant", "invalid_client", "disabled_client", "unauthorized_client"].contains(code ?? "")
            throw APIProblem(message: "Google 服务账号授权失败，请检查账号、密钥状态和系统时间",
                             googleBlock: blocked ? .service : nil)
        default: throw APIProblem(message: "Google 授权服务暂不可用，请稍后重试")
        }
        guard data.count <= 65_536, let tokens = try? JSONDecoder().decode(GoogleOAuth.Tokens.self, from: data),
              GoogleOAuth.validToken(tokens.access_token), tokens.token_type.lowercased() == "bearer",
              tokens.scope == nil || tokens.scope == GoogleOAuth.scope else {
            throw APIProblem(message: "Google 服务账号响应或只读监控权限不符合要求")
        }
        return tokens.access_token
    }
}
