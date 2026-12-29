import Foundation

enum SearchEngine: String, CaseIterable, Identifiable {
    case duckDuckGo = "DuckDuckGo"
    case google = "Google"
    case bing = "Bing"
    var id: String { rawValue }

    fileprivate var base: String {
        switch self {
        case .duckDuckGo: return "https://duckduckgo.com/"
        case .google: return "https://www.google.com/search"
        case .bing: return "https://www.bing.com/search"
        }
    }
}

/// Convierte lo que se escribe en la barra en una dirección o en una búsqueda.
enum AddressParser {
    static func url(for input: String, engine: SearchEngine) -> URL? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://"), let url = URL(string: text), url.host != nil {
            return url
        }
        let host = text.prefix { !"/?#:".contains($0) }
        let looksLikeHost = host.contains(".") && !host.hasPrefix(".") && !host.hasSuffix(".")
        if !text.contains(where: \.isWhitespace), !text.contains("@"), looksLikeHost || host == "localhost",
           let url = URL(string: "https://" + text), url.host != nil {
            return url
        }
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        guard let query = text.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URL(string: engine.base + "?q=" + query)
    }
}
