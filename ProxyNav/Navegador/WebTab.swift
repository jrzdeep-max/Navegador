import Combine
import Observation
import UIKit
import WebKit

@MainActor @Observable
final class WebTab: NSObject, Identifiable {
    let id = UUID()
    let webView: WKWebView

    private(set) var title = ""
    private(set) var url: URL?
    private(set) var progress = 0.0
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var errorMessage: String?

    @ObservationIgnored var isReady: () -> Bool = { false }
    @ObservationIgnored var willNavigate: () -> Void = {}
    @ObservationIgnored var openPopup: (WKWebViewConfiguration) -> WKWebView? = { _ in nil }
    @ObservationIgnored var requestClose: () -> Void = {}
    @ObservationIgnored private var requested: URL?
    @ObservationIgnored private var pending = false
    @ObservationIgnored private var bag: Set<AnyCancellable> = []

    init(configuration: WKWebViewConfiguration) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        bind(\.title) { $0.title = $1 ?? "" }
        bind(\.url) { if let url = $1, url.scheme != "about" { $0.url = url } }
        bind(\.estimatedProgress) { $0.progress = $1 }
        bind(\.isLoading) { $0.isLoading = $1 }
        bind(\.canGoBack) { $0.canGoBack = $1 }
        bind(\.canGoForward) { $0.canGoForward = $1 }
    }

    private func bind<Value>(_ path: KeyPath<WKWebView, Value>, _ update: @escaping (WebTab, Value) -> Void) {
        webView.publisher(for: path)
            .sink { [weak self] value in
                if let self { update(self, value) }
            }
            .store(in: &bag)
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host() ?? "Nueva pestaña"
    }

    func load(_ target: URL) {
        requested = target
        url = target
        errorMessage = nil
        guard isReady() else { pending = true; return }
        pending = false
        webView.load(URLRequest(url: target))
    }

    func loadPending() {
        if pending, let requested { load(requested) }
    }

    func reload() {
        if errorMessage != nil || webView.url == nil {
            if let target = requested ?? url { load(target) }
        } else if isReady() {
            webView.reload()
        }
    }

    private func show(_ error: Error) {
        let error = error as NSError
        // Cancelaciones y cambios de política no son fallos de carga.
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain" && error.code == 102 { return }
        if let failed = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL {
            requested = failed
            url = failed
        }
        errorMessage = error.localizedDescription
    }
}

extension WebTab: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let target = action.request.url, let scheme = target.scheme?.lowercased() else { return decisionHandler(.cancel) }

        guard ["http", "https", "about", "blob", "data"].contains(scheme) else {
            decisionHandler(.cancel)
            // Otras apps no usan el proxy: solo teléfono y correo, y solo si el usuario tocó el enlace.
            if action.navigationType == .linkActivated, ["tel", "mailto", "sms"].contains(scheme) {
                UIApplication.shared.open(target)
            }
            return
        }

        // Al tocar un enlace a otro sitio, iOS podría abrir su app (YouTube, X…), que saldría
        // sin proxy. Cargarlo desde aquí hace que se quede en el navegador.
        if action.navigationType == .linkActivated, action.targetFrame?.isMainFrame == true,
           scheme == "http" || scheme == "https", target.host() != webView.url?.host() {
            decisionHandler(.cancel)
            webView.load(action.request)
            return
        }
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        errorMessage = nil
        willNavigate()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { show(error) }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { show(error) }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { reload() }
}

extension WebTab: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        openPopup(configuration)
    }

    func webViewDidClose(_ webView: WKWebView) { requestClose() }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        present(message, from: frame, cancellable: false) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        present(message, from: frame, cancellable: true, completionHandler)
    }

    private func present(_ message: String, from frame: WKFrameInfo, cancellable: Bool, _ done: @escaping @MainActor (Bool) -> Void) {
        guard var presenter = webView.window?.rootViewController else { return done(false) }
        while let next = presenter.presentedViewController { presenter = next }
        guard !(presenter is UIAlertController), !presenter.isBeingDismissed else { return done(false) }
        let alert = UIAlertController(title: frame.securityOrigin.host, message: message, preferredStyle: .alert)
        if cancellable { alert.addAction(UIAlertAction(title: "Cancelar", style: .cancel) { _ in done(false) }) }
        alert.addAction(UIAlertAction(title: "Aceptar", style: .default) { _ in done(true) })
        presenter.present(alert, animated: true)
    }
}
