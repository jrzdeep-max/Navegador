import Foundation

/// Un proxy guardado. La contraseña no va aquí: se guarda en el llavero.
struct ProxyProfile: Identifiable, Codable, Hashable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case http, https, socks5
        var id: String { rawValue }
        var label: String {
            switch self {
            case .http: return "HTTP"
            case .https: return "HTTPS (TLS)"
            case .socks5: return "SOCKS5"
            }
        }
    }

    var id = UUID()
    var name = ""
    var kind: Kind = .http
    var host = ""
    var port = 8080
    var username = ""

    var title: String { name.isEmpty ? "\(host):\(port)" : name }
    var isValid: Bool {
        !host.isEmpty && !host.contains(where: { $0.isWhitespace || $0 == "/" || $0 == "@" })
            && (1...65535).contains(port)
    }

    /// Acepta `host:puerto`, `host:puerto:usuario:clave`, `usuario:clave@host:puerto`
    /// y cualquiera de las formas con `http://`, `https://` o `socks5://` delante.
    static func parse(_ line: String, defaultKind: Kind = .http) -> (profile: ProxyProfile, password: String)? {
        var text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("#") else { return nil }
        var profile = ProxyProfile()
        profile.kind = defaultKind
        var password = ""

        var isURL = false
        if let range = text.range(of: "://") {
            switch text[..<range.lowerBound].lowercased() {
            case "http": profile.kind = .http
            case "https": profile.kind = .https
            case "socks5", "socks5h", "socks": profile.kind = .socks5
            default: return nil
            }
            isURL = true
            text = String(text[range.upperBound...])
            while text.hasSuffix("/") { text.removeLast() }
        }
        if let at = text.lastIndex(of: "@") {
            let pair = text[..<at].split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            // En una URL las credenciales van con codificación %XX; en texto suelto, tal cual.
            let decode = { (s: String) in isURL ? (s.removingPercentEncoding ?? s) : s }
            profile.username = decode(pair[0])
            password = pair.count > 1 ? decode(pair[1]) : ""
            text = String(text[text.index(after: at)...])
        }

        var rest: String
        if text.hasPrefix("["), let end = text.firstIndex(of: "]") {   // IPv6: [::1]:1080
            profile.host = String(text[text.index(after: text.startIndex)..<end])
            rest = String(text[text.index(after: end)...])
            guard rest.hasPrefix(":") else { return nil }
            rest.removeFirst()
        } else {
            guard let colon = text.firstIndex(of: ":") else { return nil }
            profile.host = String(text[..<colon])
            rest = String(text[text.index(after: colon)...])
        }
        let parts = rest.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        guard let port = Int(parts[0]) else { return nil }
        profile.port = port
        if parts.count > 1 {
            profile.username = parts[1]
            password = parts.count > 2 ? parts[2] : ""
        }
        return profile.isValid ? (profile, password) : nil
    }
}
