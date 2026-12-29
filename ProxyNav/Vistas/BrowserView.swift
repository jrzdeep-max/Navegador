import SwiftUI
import WebKit

struct BrowserView: View {
    private enum Sheet: Identifiable {
        case proxies, tabs, settings
        var id: Self { self }
    }

    @Environment(BrowserModel.self) private var browser
    @AppStorage("searchEngine") private var engine: SearchEngine = .duckDuckGo
    @State private var sheet: Sheet?
    @State private var address = ""
    @FocusState private var editing: Bool

    var body: some View {
        let tab = browser.current
        page(tab)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) { bar(tab) }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .proxies: ProxyListView()
                case .tabs: TabsView()
                case .settings: SettingsView()
                }
            }
    }

    @ViewBuilder private func page(_ tab: WebTab) -> some View {
        if let message = tab.errorMessage {
            ContentUnavailableView {
                Label("No se pudo abrir la página", systemImage: "wifi.exclamationmark")
            } description: {
                Text(browser.proxyError ?? message)
            } actions: {
                Button("Reintentar") { tab.reload() }.buttonStyle(.borderedProminent)
                Button("Cambiar proxy") { sheet = .proxies }
            }
        } else if tab.url == nil {
            StartView { sheet = .proxies }
        } else {
            PageView(webView: tab.webView).id(tab.id)
        }
    }

    private func bar(_ tab: WebTab) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                proxyButton
                TextField("Buscar o escribir dirección", text: $address)
                    .focused($editing)
                    .keyboardType(.webSearch)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit {
                        if let url = AddressParser.url(for: address, engine: engine) { tab.load(url) }
                    }
                if editing {
                    if !address.isEmpty {
                        Button("Borrar texto", systemImage: "xmark.circle.fill") { address = "" }
                            .foregroundStyle(.secondary)
                    }
                } else if tab.isLoading {
                    Button("Detener", systemImage: "xmark") { tab.webView.stopLoading() }
                } else if tab.url != nil {
                    Button("Recargar", systemImage: "arrow.clockwise") { tab.reload() }
                }
            }
            .labelStyle(.iconOnly)
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 12))
            .overlay(alignment: .bottom) {
                if tab.isLoading {
                    ProgressView(value: min(max(tab.progress, 0), 1)).padding(.horizontal, 12)
                }
            }

            if !editing {
                HStack {
                    Button("Atrás", systemImage: "chevron.backward") { tab.webView.goBack() }.disabled(!tab.canGoBack)
                    Spacer()
                    Button("Adelante", systemImage: "chevron.forward") { tab.webView.goForward() }.disabled(!tab.canGoForward)
                    Spacer()
                    if let url = tab.url {
                        ShareLink(item: url)
                    } else {
                        Button("Compartir", systemImage: "square.and.arrow.up") {}.disabled(true)
                    }
                    Spacer()
                    Button("Pestañas", systemImage: "square.on.square") { sheet = .tabs }
                    Spacer()
                    Menu("Más", systemImage: "ellipsis.circle") {
                        Button("Nueva pestaña", systemImage: "plus") { browser.newTab() }
                        if tab.url != nil {
                            Button(browser.isBookmarked(tab.url) ? "Quitar de favoritos" : "Añadir a favoritos",
                                   systemImage: browser.isBookmarked(tab.url) ? "star.slash" : "star") { browser.toggleBookmark() }
                        }
                        Button("Proxys", systemImage: "network") { sheet = .proxies }
                        Button("Ajustes", systemImage: "gearshape") { sheet = .settings }
                    }
                }
                .labelStyle(.iconOnly)
                .font(.title3)
                .padding(.horizontal, 8)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
        .onAppear { showAddress() }
        .onChange(of: tab.id) { showAddress() }
        .onChange(of: tab.url) { showAddress() }
        .onChange(of: editing) { showAddress() }
    }

    private var proxyButton: some View {
        let active = browser.proxies.active
        return Button(active == nil ? "Sin proxy" : "Proxy \(active!.title)",
                      systemImage: browser.proxyError != nil ? "exclamationmark.shield.fill"
                        : active == nil ? "shield.slash" : "checkmark.shield.fill") { sheet = .proxies }
            .foregroundStyle(browser.proxyError != nil ? .orange : active == nil ? .secondary : Color.accentColor)
    }

    /// Al escribir se ve la dirección completa; si no, solo el sitio.
    private func showAddress() {
        let url = browser.current.url
        address = (editing ? url?.absoluteString : url?.host()) ?? ""
    }
}

private struct PageView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

private struct StartView: View {
    @Environment(BrowserModel.self) private var browser
    let openProxies: () -> Void

    var body: some View {
        List {
            Section("Conexión") {
                Button(action: openProxies) {
                    LabeledContent {
                        Text(browser.proxies.active?.title ?? "Directa, sin proxy")
                    } label: {
                        Label("Proxy", systemImage: "network")
                    }
                }
                .foregroundStyle(.primary)
            }
            Section("Favoritos") {
                if browser.bookmarks.isEmpty {
                    Text("Abre una página y toca Más › Añadir a favoritos.").foregroundStyle(.secondary)
                }
                ForEach(browser.bookmarks) { bookmark in
                    Button { browser.current.load(bookmark.url) } label: {
                        VStack(alignment: .leading) {
                            Text(bookmark.title).lineLimit(1)
                            Text(bookmark.url.host() ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    .swipeActions { Button("Eliminar", role: .destructive) { browser.remove(bookmark) } }
                }
            }
        }
    }
}
