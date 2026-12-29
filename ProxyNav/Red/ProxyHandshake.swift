import Foundation

/// Ruta de salida del tráfico: directa o a través de un proxy.
struct Route: Equatable {
    var proxy: ProxyProfile?
    var password = ""
}

enum ProxyError: LocalizedError, Equatable {
    case authentication
    case refused(String)
    case protocolError
    case unreachable(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .authentication: return "El proxy rechazó el usuario o la contraseña."
        case .refused(let why): return "El proxy no aceptó la conexión (\(why))."
        case .protocolError: return "El servidor no respondió como un proxy de este tipo. Revisa el tipo, el puerto y si pide usuario."
        case .unreachable(let why): return "No se pudo conectar (\(why))."
        case .timeout: return "Se agotó el tiempo de espera."
        }
    }
}

private let headEnd = Data("\r\n\r\n".utf8)

/// Petición que hace el navegador al relay local.
struct ClientRequest: Equatable {
    var host: String
    var port: Int
    var isConnect: Bool
    /// Bytes que hay que enviar al destino en cuanto el túnel esté listo.
    var forward: Data

    /// `nil` = faltan datos. Lanza un error si no es una petición válida.
    static func parse(_ buffer: Data) throws -> ClientRequest? {
        guard let end = buffer.range(of: headEnd) else {
            if buffer.count > 65_536 { throw ProxyError.protocolError }
            return nil
        }
        let head = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
        let rest = Data(buffer[end.upperBound...])
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().components(separatedBy: " ")
        guard first.count == 3 else { throw ProxyError.protocolError }

        if first[0].uppercased() == "CONNECT" {
            guard let (host, port) = splitAuthority(first[1], defaultPort: 443) else { throw ProxyError.protocolError }
            return ClientRequest(host: host, port: port, isConnect: true, forward: rest)
        }

        // Forma absoluta para HTTP sin cifrar: GET http://sitio/ruta HTTP/1.1
        guard first[1].lowercased().hasPrefix("http://") else { throw ProxyError.protocolError }
        let target = first[1].dropFirst(7)
        let slash = target.firstIndex(where: { $0 == "/" || $0 == "?" }) ?? target.endIndex
        guard let (host, port) = splitAuthority(String(target[..<slash]), defaultPort: 80) else { throw ProxyError.protocolError }
        var path = String(target[slash...])
        if !path.hasPrefix("/") { path = "/" + path }
        lines.removeAll { line in
            let name = line.prefix(while: { $0 != ":" }).lowercased()
            return name == "connection" || name.hasPrefix("proxy-")
        }
        // Una conexión por petición: así la siguiente siempre vuelve a pasar por aquí.
        lines.insert("\(first[0]) \(path) \(first[2])", at: 0)
        lines.append("Connection: close")
        return ClientRequest(host: host, port: port, isConnect: false,
                             forward: Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + rest)
    }

    private static func splitAuthority(_ text: String, defaultPort: Int) -> (String, Int)? {
        let host: String, tail: String
        if text.hasPrefix("["), let end = text.firstIndex(of: "]") {
            host = String(text[text.index(after: text.startIndex)..<end])
            tail = String(text[text.index(after: end)...])
        } else if let colon = text.lastIndex(of: ":") {
            host = String(text[..<colon])
            tail = String(text[colon...])
        } else {
            host = text
            tail = ""
        }
        let port = tail.isEmpty ? defaultPort : (Int(tail.dropFirst()) ?? 0)
        guard !host.isEmpty, (1...65535).contains(port) else { return nil }
        return (host, port)
    }
}

/// Negociación con el proxy remoto, sin tocar la red: recibe bytes y dice qué responder.
struct ProxyHandshake {
    enum Step: Equatable {
        case needMore
        case send(Data)
        /// Túnel listo. Trae los bytes del destino que hayan llegado pegados a la respuesta.
        case done(Data)
    }
    private enum State { case httpReply, method, auth, socksReply, finished }

    private let proxy: ProxyProfile
    private let password: String
    private let host: String
    private let port: Int
    private var state: State
    private var buffer = Data()

    init(proxy: ProxyProfile, password: String, host: String, port: Int) {
        self.proxy = proxy
        self.password = password
        self.host = host
        self.port = port
        state = proxy.kind == .socks5 ? .method : .httpReply
    }

    /// Qué significa que el proxy cuelgue ahora: muchos SOCKS5 cierran sin más si la clave es mala.
    var errorOnClose: ProxyError { state == .auth ? .authentication : .protocolError }

    /// Primer mensaje que se envía al proxy.
    func opening() -> Data {
        if proxy.kind == .socks5 {
            return Data(proxy.username.isEmpty ? [5, 1, 0] : [5, 2, 0, 2])
        }
        let authority = host.contains(":") ? "[\(host)]:\(port)" : "\(host):\(port)"
        var head = "CONNECT \(authority) HTTP/1.1\r\nHost: \(authority)\r\n"
        if !proxy.username.isEmpty {
            let token = Data("\(proxy.username):\(password)".utf8).base64EncodedString()
            head += "Proxy-Authorization: Basic \(token)\r\n"
        }
        return Data((head + "\r\n").utf8)
    }

    mutating func receive(_ data: Data) throws -> Step {
        buffer.append(data)
        let bytes = [UInt8](buffer)
        switch state {
        case .httpReply:
            guard let end = buffer.range(of: headEnd) else {
                if !bytes.starts(with: Array("HTTP/".utf8.prefix(bytes.count))) || bytes.count > 65_536 {
                    throw ProxyError.protocolError
                }
                return .needMore
            }
            let head = String(decoding: buffer[buffer.startIndex..<end.lowerBound], as: UTF8.self)
            let status = head.components(separatedBy: "\r\n")[0].split(separator: " ", maxSplits: 2)
            guard head.hasPrefix("HTTP/"), status.count >= 2, let code = Int(status[1]) else { throw ProxyError.protocolError }
            if code == 407 { throw ProxyError.authentication }
            guard (200..<300).contains(code) else { throw ProxyError.refused("código \(code)") }
            state = .finished
            return .done(Data(buffer[end.upperBound...]))

        case .method:
            guard bytes.count >= 2 else { return .needMore }
            guard bytes[0] == 5 else { throw ProxyError.protocolError }
            consume(2)
            switch bytes[1] {
            case 0:
                state = .socksReply
                return .send(try connectRequest())
            case 2 where !proxy.username.isEmpty:
                let user = Array(proxy.username.utf8), pass = Array(password.utf8)
                guard user.count <= 255, pass.count <= 255 else { throw ProxyError.authentication }
                state = .auth
                return .send(Data([1, UInt8(user.count)] + user + [UInt8(pass.count)] + pass))
            default:
                throw ProxyError.authentication
            }

        case .auth:
            guard bytes.count >= 2 else { return .needMore }
            guard bytes[1] == 0 else { throw ProxyError.authentication }
            consume(2)
            state = .socksReply
            return .send(try connectRequest())

        case .socksReply:
            guard bytes.count >= 2 else { return .needMore }
            guard bytes[0] == 5 else { throw ProxyError.protocolError }
            guard bytes[1] == 0 else { throw ProxyError.refused(Self.socksReason(bytes[1])) }
            guard bytes.count >= 5 else { return .needMore }
            let addressLength: Int
            switch bytes[3] {
            case 1: addressLength = 4
            case 3: addressLength = 1 + Int(bytes[4])
            case 4: addressLength = 16
            default: throw ProxyError.protocolError
            }
            let total = 4 + addressLength + 2
            guard bytes.count >= total else { return .needMore }
            consume(total)
            state = .finished
            return .done(buffer)

        case .finished:
            return .done(Data())
        }
    }

    private mutating func consume(_ count: Int) { buffer = Data(buffer.dropFirst(count)) }

    /// El nombre viaja sin resolver, para que el DNS lo haga el proxy y no el iPhone.
    private func connectRequest() throws -> Data {
        var message: [UInt8] = [5, 1, 0]
        var v4 = in_addr(), v6 = in6_addr()
        if inet_pton(AF_INET, host, &v4) == 1 {
            message += [1] + withUnsafeBytes(of: &v4) { Array($0) }
        } else if inet_pton(AF_INET6, host, &v6) == 1 {
            message += [4] + withUnsafeBytes(of: &v6) { Array($0) }
        } else {
            let name = Array(host.utf8)
            guard name.count <= 255 else { throw ProxyError.protocolError }
            message += [3, UInt8(name.count)] + name
        }
        message += [UInt8(port >> 8), UInt8(port & 0xff)]
        return Data(message)
    }

    private static func socksReason(_ code: UInt8) -> String {
        switch code {
        case 2: return "no permitido por sus reglas"
        case 3, 4: return "destino inaccesible"
        case 5: return "destino rechazó la conexión"
        case 6: return "tiempo agotado"
        default: return "código SOCKS \(code)"
        }
    }
}
