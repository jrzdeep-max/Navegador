import Foundation
import Network
import Observation
import WebKit

struct Bookmark: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var url: URL
}

@MainActor @Observable
final class BrowserModel {
    let proxies = ProxyStore()
    private(set) var tabs: [WebTab] = []
    private(set) var selectedID: UUID?
    private(set) var bookmarks: [Bookmark]
    private(set) var relayReady = false
    var proxyError: String?

    @ObservationIgnored private var relay: ProxyRelay!
    @ObservationIgnored private var relayPort: UInt16?
    @ObservationIgnored private var starting = false
    @ObservationIgnored private let dataStore = WKWebsiteDataStore.default()

    init() {
        bookmarks = UserDefaults.standard.data(forKey: "bookmarks")
            .flatMap { try? JSONDecoder().decode([Bookmark].self, from: $0) } ?? []
        relay = ProxyRelay(route: proxies.route) { [weak self] error in
            Task { @MainActor [weak self] in self?.proxyError = error.localizedDescription }
        }
        newTab()
    }

    var current: WebTab { tabs.first { $0.id == selectedID } ?? tabs[0] }

    // MARK: Proxy

    /// Ninguna pestaña carga nada hasta que el relay está escuchando.
    func startRelay() async {
        guard !starting else { return }
        starting = true
        defer { starting = false }
        relayReady = false
        do {
            let port = try await relay.start(preferredPort: relayPort)
            if port != relayPort {
                dataStore.proxyConfigurations = [.localRelay(port: port)]
                relayPort = port
            }
            relayReady = true
            tabs.forEach { $0.loadPending() }
        } catch {
            proxyError = "No se pudo iniciar la conexión interna: \(error.localizedDescription)"
        }
    }

    /// Cambia de proxy (`nil` = conexión directa), corta lo abierto y recarga las pestañas.
    func activate(_ profile: ProxyProfile?) {
        proxies.setActive(profile?.id)
        applyRoute()
    }

    func save(_ profile: ProxyProfile, password: String) {
        proxies.save(profile, password: password)
        if profile.id == proxies.activeID { applyRoute() }
    }

    private func applyRoute() {
        proxyError = nil
        tabs.forEach { $0.webView.stopLoading() }
        relay.setRoute(proxies.route)
        tabs.forEach { $0.reload() }
    }

    // MARK: Pestañas

    func newTab(_ url: URL? = nil) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore
        configuration.allowsInlineMediaPlayback = true
        // WebRTC usa UDP, que no pasa por el proxy y podría revelar la IP real.
        configuration.userContentController.addUserScript(WKUserScript(
            source: """
            for (const k of ['RTCPeerConnection', 'webkitRTCPeerConnection', 'RTCDataChannel']) {
              try { Object.defineProperty(window, k, { value: undefined, writable: false, configurable: false }) } catch (e) {}
            }
            """, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let tab = add(configuration)
        if let url { tab.load(url) }
    }

    @discardableResult
    private func add(_ configuration: WKWebViewConfiguration) -> WebTab {
        let tab = WebTab(configuration: configuration)
        tab.isReady = { [weak self] in self?.relayReady ?? false }
        tab.willNavigate = { [weak self] in self?.proxyError = nil }
        tab.openPopup = { [weak self] in self?.add($0).webView }
        tab.requestClose = { [weak self, weak tab] in
            if let tab { self?.close(tab) }
        }
        tabs.append(tab)
        selectedID = tab.id
        return tab
    }

    func select(_ tab: WebTab) { selectedID = tab.id }

    func close(_ tab: WebTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.webView.stopLoading()
        tabs.remove(at: index)
        if tabs.isEmpty {
            newTab()
        } else if selectedID == tab.id {
            selectedID = tabs[min(index, tabs.count - 1)].id
        }
    }

    // MARK: Favoritos y datos

    func isBookmarked(_ url: URL?) -> Bool { bookmarks.contains { $0.url == url } }

    func toggleBookmark() {
        guard let url = current.url else { return }
        if isBookmarked(url) {
            bookmarks.removeAll { $0.url == url }
        } else {
            bookmarks.append(Bookmark(title: current.displayTitle, url: url))
        }
        saveBookmarks()
    }

    func remove(_ bookmark: Bookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        saveBookmarks()
    }

    private func saveBookmarks() {
        UserDefaults.standard.set(try? JSONEncoder().encode(bookmarks), forKey: "bookmarks")
    }

    /// Borra cookies, caché y sesiones, y cierra las pestañas.
    func clearData() async {
        tabs.forEach { $0.webView.stopLoading() }
        tabs.removeAll()
        newTab()
        await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
}
