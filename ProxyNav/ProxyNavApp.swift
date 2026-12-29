import SwiftUI

@main
struct ProxyNavApp: App {
    @State private var browser = BrowserModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            BrowserView()
                .environment(browser)
                .task { await browser.startRelay() }
        }
        .onChange(of: phase) { old, new in
            // iOS puede cerrar los puertos locales mientras la app está suspendida.
            if old == .background { Task { await browser.startRelay() } }
        }
    }
}
