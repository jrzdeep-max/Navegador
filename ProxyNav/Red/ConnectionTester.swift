import Foundation
import Network

/// Comprueba con qué IP te ven los sitios usando una ruta concreta.
enum ConnectionTester {
    struct Result: Equatable {
        var ip: String
        var country: String
        var milliseconds: Int
    }

    private final class ErrorBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: ProxyError?
        var value: ProxyError? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    static func check(_ route: Route) async throws -> Result {
        let box = ErrorBox()
        let relay = ProxyRelay(route: route) { box.value = $0 }
        defer { relay.stop() }
        let port = try await relay.start()

        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 25
        configuration.proxyConfigurations = [.localRelay(port: port)]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        let start = Date()
        do {
            let (data, _) = try await session.data(from: URL(string: "https://www.cloudflare.com/cdn-cgi/trace")!)
            var fields: [String: String] = [:]
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                let pair = line.split(separator: "=", maxSplits: 1).map(String.init)
                if pair.count == 2 { fields[pair[0]] = pair[1] }
            }
            guard let ip = fields["ip"] else { throw ProxyError.protocolError }
            let code = fields["loc"] ?? ""
            return Result(ip: ip,
                          country: Locale.current.localizedString(forRegionCode: code) ?? code,
                          milliseconds: Int(Date().timeIntervalSince(start) * 1000))
        } catch {
            throw box.value ?? error
        }
    }
}

extension ProxyConfiguration {
    static func localRelay(port: UInt16) -> ProxyConfiguration {
        var configuration = ProxyConfiguration(
            httpCONNECTProxy: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))
        // Si el relay no responde, la página falla; nunca se sale sin proxy.
        configuration.allowFailover = false
        return configuration
    }
}
