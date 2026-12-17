import Foundation
import Network

/// One HEAD request over a pinned route, with no subprocess, cookies or redirects.
/// A missing proxy or tunnel fails closed. All callbacks run on the main queue.
@MainActor
final class SiteProbeProcess {
    private var continuation: CheckedContinuation<SiteReading, Never>?
    private var connection: NWConnection?
    private var monitor: NWPathMonitor?
    private var deadline: DispatchWorkItem?
    private var start = 0.0
    private var buffer = Data()

    static func parameters(route: SiteRoute, interfaces: [NWInterface]) -> NWParameters? {
        let parameters = NWParameters.tls
        let privacy = NWParameters.PrivacyContext(description: "Desktop network card probe")
        privacy.disableLogging()
        switch route {
        case .proxy(let number):
            guard let raw = UInt16(exactly: number), raw > 0, let port = NWEndpoint.Port(rawValue: raw) else { return nil }
            var proxy = ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: port))
            proxy.allowFailover = false
            privacy.proxyConfigurations = [proxy]
        case .tunnel(let name, _):
            guard name.hasPrefix("utun"), let interface = interfaces.first(where: { $0.name == name }) else { return nil }
            parameters.requiredInterface = interface
            parameters.preferNoProxies = true
        }
        parameters.setPrivacyContext(privacy)
        return parameters
    }

    static func status(_ header: Data) -> Int? {
        guard let end = header.firstIndex(of: 10), end < 1024,
              let first = String(data: header.prefix(upTo: end), encoding: .ascii) else { return nil }
        let parts = first.split(whereSeparator: \.isWhitespace)
        guard parts.count >= 2, ["HTTP/1.0", "HTTP/1.1"].contains(parts[0]),
              let code = Int(parts[1]), (100...599).contains(code) else { return nil }
        return code
    }

    func run(site: ProbeSite, route: SiteRoute) async -> SiteReading {
        guard !Task.isCancelled,
              ProbeSite.all.contains(where: { $0.id == site.id && $0.url == site.url }),
              let url = URL(string: site.url), url.scheme == "https", let host = url.host else { return SiteReading() }
        return await withTaskCancellationHandler(operation: {
            await withCheckedContinuation { result in
                continuation = result
                start = ProcessInfo.processInfo.systemUptime
                let timeout = DispatchWorkItem { [weak self] in self?.finish(error: 28) }
                deadline = timeout
                DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: timeout)
                switch route {
                case .proxy:
                    connect(host, route, interfaces: [])
                case .tunnel(let name, _):
                    let path = NWPathMonitor()
                    monitor = path
                    path.pathUpdateHandler = { [weak self] update in
                        Task { @MainActor in
                            guard let self, self.monitor != nil else { return }
                            self.monitor?.cancel()
                            self.monitor = nil
                            guard update.availableInterfaces.contains(where: { $0.name == name }),
                                  SiteRoute.shadowrocket() == route else { self.finish(error: 7); return }
                            self.connect(host, route, interfaces: update.availableInterfaces)
                        }
                    }
                    path.start(queue: .main)
                }
            }
        }, onCancel: { [weak self] in
            Task { @MainActor in self?.finish(error: 42) }
        })
    }

    private func connect(_ host: String, _ route: SiteRoute, interfaces: [NWInterface]) {
        guard let options = Self.parameters(route: route, interfaces: interfaces) else { finish(error: 7); return }
        let socket = NWConnection(host: NWEndpoint.Host(host), port: 443, using: options)
        connection = socket
        socket.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                guard let self, let connection = self.connection else { return }
                switch state {
                case .ready:
                    let request = "HEAD / HTTP/1.1\r\nHost: \(host)\r\nUser-Agent: HomeAtlas-Status/1.1\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(request.utf8), completion: .contentProcessed { [weak self] error in
                        Task { @MainActor in
                            if error != nil { self?.finish(error: 7) } else { self?.read() }
                        }
                    })
                case .failed(.tls): self.finish(error: 35)
                case .failed, .cancelled: self.finish(error: 7)
                default: break
                }
            }
        }
        socket.start(queue: .main)
    }

    private func read() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 1024) { [weak self] bytes, _, eof, error in
            Task { @MainActor in
                guard let self, self.connection != nil else { return }
                if let bytes { self.buffer.append(bytes) }
                if let code = Self.status(self.buffer) { self.finish(code: code) }
                else if error != nil || eof || self.buffer.count >= 1024 || self.buffer.contains(10) { self.finish(error: 7) }
                else { self.read() }
            }
        }
    }

    private func finish(code: Int = 0, error: Int32 = 0) {
        guard let pending = continuation else { return }
        continuation = nil
        deadline?.cancel()
        deadline = nil
        monitor?.cancel()
        monitor = nil
        connection?.cancel()
        connection = nil
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        pending.resume(returning: SiteReading.decode(output: "\(code) \(elapsed)", exitCode: error))
    }
}
