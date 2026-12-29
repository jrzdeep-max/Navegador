import SwiftUI

struct SettingsView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @AppStorage("searchEngine") private var engine: SearchEngine = .duckDuckGo
    @State private var confirming = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Buscador", selection: $engine) {
                    ForEach(SearchEngine.allCases) { Text($0.rawValue).tag($0) }
                }
                Section {
                    Button("Borrar datos de navegación", role: .destructive) { confirming = true }
                } footer: {
                    Text("Borra cookies, caché y sesiones iniciadas, y cierra las pestañas. Los favoritos y los proxys se conservan.")
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
            .confirmationDialog("¿Borrar los datos de navegación?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Borrar", role: .destructive) {
                    Task {
                        await browser.clearData()
                        dismiss()
                    }
                }
            }
        }
    }
}
