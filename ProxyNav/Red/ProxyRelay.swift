import Foundation
import Network

/// Proxy local mínimo por el que pasa TODO el tráfico del navegador.
///
/// WebKit se conecta siempre a 127.0.0.1 y este relay sale al destino por la ruta elegida.
/// Se hace así, en vez de dar el proxy remoto directamente a WebKit, porque WebKit:
///  - puede reutilizar conexiones abiertas tras cambiar de proxy (bug 316948),
///  - falla al usar un proxy por TLS (bug 264307),
///  - no siempre envía las credenciales (bug 264309).
/// Al cambiar de ruta se cortan todos los túneles, así que nada sigue saliendo por la anterior.
final class ProxyRelay: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ProxyRelay")
    private var listener: NWListener?
    private var tunnels: [ObjectIdentifier: Tunnel] = [:]
    private var route: Route
    private let onError: @Sendable (ProxyError) -> Void

    init(route: Route = Route(), onError: @escaping @Sendable (ProxyError) -> Void = { _ in }) {
        self.route = route
        self.onError = onError
    }

    func setRoute(_ newRoute: Route) {
        queue.sync {
            route = newRoute
            closeTunnels()
        }
    }

    /// Arranca (o reinicia) y devuelve el puerto local.
    func start(preferredPort: UInt16? = nil) async throws -> UInt16 {
        stop()
        var candidates = (0..<8).map { _ in UInt16.random(in: 49_152...65_000) }
        if let preferredPort { candidates.insert(preferredPort, at: 0) }
        var lastError: Error = ProxyError.unreachable("relay local")
        for port in candidates {
            do {
                try await listen(on: port)
                return port
            } catch { lastError = error }
        }
        throw lastError
    }

    func stop() {
        queue.sync {
            listener?.stateUpdateHandler = nil
            listener?.newConnectionHandler = nil
            listener?.cancel()
            listener = nil
            closeTunnels()
        }
    }

    private func listen(on port: UInt16) async throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Solo loopback: nadie en la red Wi‑Fi puede usar este puerto.
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let new = try NWListener(using: parameters)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { [self] in
                var resumed = false
                new.newConnectionHandler = { [weak self] in self?.accept($0) }
                new.stateUpdateHandler = { state in
                    guard !resumed else { return }
                    switch state {
                    case .ready:
                        resumed = true
                        continuation.resume()
                    case .failed(let error), .waiting(let error):
                        resumed = true
                        new.cancel()
                        continuation.resume(throwing: error)
                    case .cancelled:
                        resumed = true
                        continuation.resume(throwing: CancellationError())
                    default: break
                    }
                }
                listener = new
                new.start(queue: queue)
            }
        }
    }

    private func accept(_ connection: NWConnection) {
        let tunnel = Tunnel(client: connection, route: route, queue: queue)
        let key = ObjectIdentifier(tunnel)
        tunnels[key] = tunnel
        tunnel.onClose = { [weak self] error in
            self?.tunnels[key] = nil
            if let error { self?.onError(error) }
        }
        tunnel.start()
    }

    private func closeTunnels() {
        let open = tunnels.values
        tunnels.removeAll()
        open.forEach { $0.close() }
    }
}

/// Una conexión del navegador y su salida. Todo ocurre en la cola del relay.
private final class Tunnel: @unchecked Sendable {
    var onClose: ((ProxyError?) -> Void)?
    private let client: NWConnection
    private let route: Route
    private let queue: DispatchQueue
    private var upstream: NWConnection?
    private var buffer = Data()
    private var established = false
    private var closed = false
    private var finishedSides = 0

    init(client: NWConnection, route: Route, queue: DispatchQueue) {
        self.client = client
        self.route = route
        self.queue = queue
    }

    func start() {
        client.stateUpdateHandler = { [weak self] state in
            if case .failed = state { self?.close() }
        }
        client.start(queue: queue)
        readRequest()
    }

    func close(_ error: ProxyError? = nil) {
        guard !closed else { return }
        closed = true
        client.stateUpdateHandler = nil
        upstream?.stateUpdateHandler = nil
        client.cancel()
        upstream?.cancel()
        onClose?(error)
        onClose = nil
    }

    private func fail(_ error: ProxyError) {
        guard !closed else { return }
        guard !established else { return close() }
        established = true
        let reply = Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
        // Los fallos de un sitio concreto en conexión directa no son culpa del proxy.
        let report = route.proxy == nil ? nil : error
        client.send(content: reply, completion: .contentProcessed { _ in self.close(report) })
    }

    private func readRequest() {
        client.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, isComplete, error in
            guard !closed else { return }
            buffer.append(data ?? Data())
            do {
                if let request = try ClientRequest.parse(buffer) {
                    connect(request)
                } else if isComplete || error != nil {
                    close()
                } else {
                    readRequest()
                }
            } catch { close() }
        }
    }

    private func connect(_ request: ClientRequest) {
        let host = route.proxy?.host ?? request.host
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: route.proxy?.port ?? request.port)) else { return fail(.protocolError) }
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        let tls = route.proxy?.kind == .https ? NWProtocolTLS.Options() : nil
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: NWParameters(tls: tls, tcp: tcp))
        upstream = connection

        queue.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, !self.established else { return }
            self.fail(.timeout)
        }
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                guard let proxy = self.route.proxy else { return self.finish(request, early: Data()) }
                var handshake = ProxyHandshake(proxy: proxy, password: self.route.password,
                                               host: request.host, port: request.port)
                self.send(handshake.opening()) { self.negotiate(&handshake, request) }
            case .waiting(let error), .failed(let error):
                self.fail(.unreachable(error.localizedDescription))
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func negotiate(_ handshake: inout ProxyHandshake, _ request: ClientRequest) {
        var current = handshake
        upstream?.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, _, _ in
            guard !closed, !established else { return }
            guard let data, !data.isEmpty else {
                return fail(current.errorOnClose)
            }
            do {
                switch try current.receive(data) {
                case .needMore: negotiate(&current, request)
                case .send(let reply): send(reply) { self.negotiate(&current, request) }
                case .done(let early): finish(request, early: early)
                }
            } catch { fail(error as? ProxyError ?? .protocolError) }
        }
    }

    private func finish(_ request: ClientRequest, early: Data) {
        guard !closed, !established else { return }
        established = true
        let reply = (request.isConnect ? Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8) : Data()) + early
        if !reply.isEmpty { client.send(content: reply, completion: .contentProcessed { _ in }) }
        if !request.forward.isEmpty { upstream?.send(content: request.forward, completion: .contentProcessed { _ in }) }
        guard let upstream else { return }
        pipe(from: client, to: upstream)
        pipe(from: upstream, to: client)
    }

    private func send(_ data: Data, then next: @escaping () -> Void) {
        upstream?.send(content: data, completion: .contentProcessed { [self] error in
            if let error { fail(.unreachable(error.localizedDescription)) } else { next() }
        })
    }

    private func pipe(from source: NWConnection, to target: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, isComplete, error in
            guard !closed else { return }
            if error != nil { return close() }
            if let data, !data.isEmpty {
                target.send(content: data, completion: .contentProcessed { [self] error in
                    if error != nil { return close() }
                    isComplete ? endSide(target) : pipe(from: source, to: target)
                })
            } else if isComplete {
                endSide(target)
            } else {
                pipe(from: source, to: target)
            }
        }
    }

    private func endSide(_ target: NWConnection) {
        target.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [self] _ in
            finishedSides += 1
            if finishedSides == 2 { close() }
        })
    }
}
