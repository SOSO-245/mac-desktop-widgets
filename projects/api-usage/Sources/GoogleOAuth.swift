import AppKit
import CryptoKit
import Network

/// Only the application keychain should persist this value.
struct GoogleCredential: Codable {
    let clientID: String
    let clientSecret: String
    let refreshToken: String
}

enum GoogleOAuth {
    static let scope = "https://www.googleapis.com/auth/monitoring.read"
    static let tokenURL = URL(string: "https://oauth2.googleapis.com/token")!
    static let cancelled = APIProblem(message: "已取消 Google 授权")

    struct Client: Decodable {
        let client_id: String
        let client_secret: String?
        struct File: Decodable { let installed: Client }

        static func load(_ data: Data) throws -> Client {
            // Import only the desktop client fields. Never use URLs supplied by a file.
            guard data.count <= 65_536,
                  let client = try? JSONDecoder().decode(File.self, from: data).installed,
                  client.client_id.range(of: #"\A[A-Za-z0-9_-]{1,200}\.apps\.googleusercontent\.com\z"#,
                                         options: .regularExpression) != nil,
                  client.client_secret.map(GoogleOAuth.validToken) ?? true else {
                throw APIProblem(message: "请选择 Google Cloud 下载的桌面应用 OAuth 客户端 JSON 文件")
            }
            return client
        }
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func random() -> String {
        var rng = SystemRandomNumberGenerator()
        return base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &rng) }))
    }

    static func authorizationURL(clientID: String, redirect: String, state: String, verifier: String) -> URL {
        let challenge = base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        var url = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        url.queryItems = [
            "client_id": clientID, "redirect_uri": redirect, "response_type": "code",
            "scope": scope, "access_type": "offline", "prompt": "consent",
            "state": state, "code_challenge": challenge, "code_challenge_method": "S256"
        ].map { URLQueryItem(name: $0.key, value: $0.value) }
        return url.url!
    }

    @MainActor static func authorize(client: Client) async throws -> GoogleCredential {
        let verifier = random(), state = random()
        let callback = try GoogleLoopback(state: state)
        let (code, redirect) = try await callback.wait { redirect in
            NSWorkspace.shared.open(authorizationURL(clientID: client.client_id, redirect: redirect,
                                                     state: state, verifier: verifier))
        }
        let tokens = try await exchange(client: client, fields: [
            "grant_type": "authorization_code", "code": code, "redirect_uri": redirect, "code_verifier": verifier
        ])
        guard let refresh = tokens.refresh_token, validToken(refresh) else {
            throw APIProblem(message: "未获得 Google 离线授权，请重新连接")
        }
        return GoogleCredential(clientID: client.client_id, clientSecret: client.client_secret ?? "", refreshToken: refresh)
    }

    static func accessToken(for credential: GoogleCredential) async throws -> String {
        let client = Client(client_id: credential.clientID, client_secret: credential.clientSecret)
        return try await exchange(client: client, fields: [
            "grant_type": "refresh_token", "refresh_token": credential.refreshToken
        ]).access_token
    }

    struct Tokens: Decodable {
        let access_token: String
        let token_type: String
        let refresh_token: String?
        let scope: String?
    }

    static func validToken(_ s: String) -> Bool {
        !s.isEmpty && s.utf8.count <= 8192 && s.utf8.allSatisfy { (33...126).contains($0) }
    }

    static func exchange(client: Client, fields: [String: String],
                         config: URLSessionConfiguration = .ephemeral) async throws -> Tokens {
        if Task.isCancelled { throw cancelled }
        var values = fields
        values["client_id"] = client.client_id
        if let secret = client.client_secret, !secret.isEmpty { values["client_secret"] = secret }
        var request = URLRequest(url: tokenURL)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data(values.map { name, value in
            name + "=" + (value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")
        }.joined(separator: "&").utf8)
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
            if Task.isCancelled { throw cancelled }
            throw APIProblem(message: "无法连接 Google 授权服务，请检查网络")
        }
        if Task.isCancelled { throw cancelled }
        guard let http = response as? HTTPURLResponse, http.url == tokenURL else {
            throw APIProblem(message: "Google 授权响应地址无效")
        }
        switch http.statusCode {
        case 200: break
        case 300...399: throw APIProblem(message: "已拒绝 Google 授权接口重定向")
        case 400, 401, 403:
            // Allow-list only the OAuth code. Descriptions may contain sensitive details.
            struct Failure: Decodable { let error: String }
            let code = data.count <= 65_536 ? (try? JSONDecoder().decode(Failure.self, from: data))?.error : nil
            switch code {
            case "invalid_grant" where fields["grant_type"] == "refresh_token":
                throw APIProblem(message: "Google 授权已过期或被撤销，请点“重新授权”并在浏览器确认", googleBlock: .grant)
            case "invalid_grant":
                throw APIProblem(message: "Google 授权码无效或已过期，请重新发起授权")
            case "invalid_client", "deleted_client", "disabled_client", "unauthorized_client":
                throw APIProblem(message: "Google OAuth 客户端无效或不可用，请重新选择有效的桌面客户端 JSON", googleBlock: .client)
            case "access_denied", "invalid_scope", "admin_policy_enforced", "org_internal":
                throw APIProblem(message: "Google 拒绝了授权，请检查账号访问策略和监测只读权限", googleBlock: .permission)
            default:
                throw APIProblem(message: "Google 授权请求失败（HTTP \(http.statusCode)），请重试或检查桌面客户端")
            }
        case 429: throw APIProblem(message: "Google 授权请求受限，请稍后重试")
        default: throw APIProblem(message: "Google 授权服务暂不可用，请稍后重试")
        }
        guard let tokens = try? JSONDecoder().decode(Tokens.self, from: data),
              validToken(tokens.access_token), tokens.token_type.lowercased() == "bearer",
              tokens.scope == nil || tokens.scope == scope else {
            throw APIProblem(message: "Google 授权响应或只读监控权限不符合要求")
        }
        return tokens
    }

    /// Ignore unrelated browser requests or bad states and keep waiting for the true callback.
    static func callback(_ request: String, port: UInt16, state: String) -> Result<String, APIProblem>? {
        let lines = request.components(separatedBy: "\r\n")
        let parts = lines[0].components(separatedBy: " ")
        let host = "127.0.0.1:\(port)"
        let hosts = lines.dropFirst().filter { $0.lowercased().hasPrefix("host:") }
        guard request.hasSuffix("\r\n\r\n"), hosts.count == 1,
              hosts.first?.dropFirst(5).trimmingCharacters(in: .whitespaces) == host,
              parts.count == 3, parts[0] == "GET", parts[2] == "HTTP/1.1",
              parts[1].hasPrefix("/?"), !parts[1].contains("#"),
              let query = URLComponents(string: parts[1])?.queryItems else { return nil }
        var fields = [String: String]()
        for item in query {
            guard fields[item.name] == nil else { return nil }
            fields[item.name] = item.value ?? ""
        }
        guard fields["state"] == state, fields["iss"] == nil || fields["iss"] == "https://accounts.google.com" else { return nil }
        if let error = fields["error"], fields["code"] == nil {
            return .failure(error == "access_denied" ? cancelled : APIProblem(message: "Google 未授予权限，请检查 OAuth 客户端设置"))
        }
        guard fields["error"] == nil, let code = fields["code"], validToken(code) else { return nil }
        return .success(code)
    }
}

@MainActor private final class GoogleLoopback {
    private let listener: NWListener
    private let state: String
    private var clients: [NWConnection] = []
    private var pending: CheckedContinuation<(String, String), Error>?
    private let unavailable = APIProblem(message: "无法在本机接收 Google 授权，请重试")

    init(state: String) throws {
        self.state = state
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        do { listener = try NWListener(using: params) }
        catch { throw APIProblem(message: "无法创建 Google 本地授权窗口，请重试") }
    }

    func wait(open: @escaping @MainActor @Sendable (String) -> Bool) async throws -> (String, String) {
        defer {
            listener.cancel()
            clients.forEach { $0.cancel() }
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                if Task.isCancelled { fail(GoogleOAuth.cancelled); return }
                listener.stateUpdateHandler = { [weak self] status in
                    Task { @MainActor in
                        guard let self, self.pending != nil else { return }
                        switch status {
                        case .ready:
                            guard let port = self.listener.port, open("http://127.0.0.1:\(port.rawValue)") else {
                                self.fail(APIProblem(message: "无法打开默认浏览器，请重试")); return
                            }
                        case .failed: self.fail(self.unavailable)
                        default: break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] client in
                    Task { @MainActor [weak self, client] in
                        guard let self, self.pending != nil, self.clients.count < 8 else { client.cancel(); return }
                        self.clients.append(client)
                        client.start(queue: .main)
                        self.receive(client, data: Data())
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak client] in
                            if let client { self?.close(client) }
                        }
                    }
                }
                listener.start(queue: .main)
                DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self] in
                    self?.fail(APIProblem(message: "Google 授权超时，请重新连接"))
                }
            }
        } onCancel: {
            Task { @MainActor in self.fail(GoogleOAuth.cancelled) }
        }
    }

    private func fail(_ error: APIProblem) {
        pending?.resume(throwing: error)
        pending = nil
    }

    private func close(_ client: NWConnection) {
        client.cancel()
        clients.removeAll { $0 === client }
    }

    private func receive(_ client: NWConnection, data: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16_384 - data.count) { [weak self] chunk, _, done, error in
            Task { @MainActor in
                guard let self, self.pending != nil, let port = self.listener.port?.rawValue,
                      let chunk, !chunk.isEmpty, error == nil else { self?.close(client); return }
                let bytes = data + chunk
                guard bytes.range(of: Data("\r\n\r\n".utf8)) != nil else {
                    if done || bytes.count >= 16_384 { self.close(client) }
                    else { self.receive(client, data: bytes) }
                    return
                }
                guard let request = String(data: bytes, encoding: .utf8),
                      let result = GoogleOAuth.callback(request, port: port, state: self.state) else {
                    self.close(client); return
                }
                self.listener.cancel()
                self.clients.removeAll { $0 === client }
                let body = "已收到 Google 回应，请关闭此页并返回「API 用量卡片」查看结果。"
                let headers = ["HTTP/1.1 200 OK", "Content-Type: text/plain; charset=utf-8",
                               "Content-Length: \(body.utf8.count)", "Cache-Control: no-store",
                               "Referrer-Policy: no-referrer", "Connection: close"]
                let reply = headers.joined(separator: "\r\n") + "\r\n\r\n" + body
                client.send(content: Data(reply.utf8), completion: .contentProcessed { _ in client.cancel() })
                self.pending?.resume(with: result.map { ($0, "http://127.0.0.1:\(port)") }.mapError { $0 as Error })
                self.pending = nil
            }
        }
    }
}
