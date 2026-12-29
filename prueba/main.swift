import AppKit
import Network
import WebKit
setbuf(stdout, nil)
final class Nav: NSObject, WKNavigationDelegate {
  var c: CheckedContinuation<String, Never>?
  func webView(_ w: WKWebView, didFinish n: WKNavigation!) { c?.resume(returning: "OK title=\(w.title ?? "") url=\(w.url!)"); c = nil }
  func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) { c?.resume(returning: "FALLO \(e.localizedDescription)"); c = nil }
}
@MainActor func run() async {
  let routes = ["http://127.0.0.1:7001","http://u:p%40ss@127.0.0.1:7002","socks5://127.0.0.1:7003","socks5://u:p%40ss@127.0.0.1:7004","http://u:mal@127.0.0.1:7002","socks5://u:mal@127.0.0.1:7004","http://127.0.0.1:7999"]
  func route(_ s: String) -> Route { let p = ProxyProfile.parse(s)!; return Route(proxy: p.profile, password: p.password) }
  for r in [nil] + routes.map(Optional.some) {
    do { let x = try await ConnectionTester.check(r.map(route) ?? Route()); print("TESTER", r ?? "directa", "OK", x.country, x.milliseconds, "ms") }
    catch { print("TESTER", r ?? "directa", "ERROR", error.localizedDescription) }
  }
  let relay = ProxyRelay(onError: { print("  aviso:", $0.localizedDescription) })
  let port = try! await relay.start()
  let store = WKWebsiteDataStore.nonPersistent(); store.proxyConfigurations = [.localRelay(port: port)]
  let conf = WKWebViewConfiguration(); conf.websiteDataStore = store
  let web = WKWebView(frame: .init(x: 0, y: 0, width: 400, height: 700), configuration: conf); let nav = Nav(); web.navigationDelegate = nav
  func load(_ u: String) async -> String { await withCheckedContinuation { c in nav.c = c; web.load(URLRequest(url: URL(string: u)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 25)) } }
  for r in [nil] + routes.map(Optional.some) {
    relay.setRoute(r.map(route) ?? Route())
    for u in ["https://example.com/", "http://neverssl.com/"] { print("WEB", r ?? "directa", u, await load(u)) }
  }
  relay.setRoute(Route()); let p2 = try! await relay.start(preferredPort: port); print("REINICIO mismo puerto:", p2 == port, await load("https://example.com/"))
  relay.stop(); print("RELAY PARADO", await load("https://example.com/"))
  exit(0)
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
Task { @MainActor in await run() }
app.run()
