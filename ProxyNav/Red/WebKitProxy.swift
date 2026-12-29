import Foundation
import Network
import WebKit

extension WKWebsiteDataStore {
    /// Envía todo el tráfico web al relay local.
    ///
    /// Usa la propiedad de Objective‑C en vez de la de Swift: esta última vive en
    /// `libswiftWebKit.dylib`, que falta en algunas versiones de iOS y cierra la app al abrirla.
    func useLocalRelay(port: UInt16) {
        let endpoint = nw_endpoint_create_host("127.0.0.1", String(port))
        let configuration = nw_proxy_config_create_http_connect(endpoint, nil)
        // Si el relay no responde, la página falla; nunca se sale sin proxy.
        nw_proxy_config_set_failover_allowed(configuration, false)
        setValue([configuration] as NSArray, forKey: "proxyConfigurations")
    }
}
