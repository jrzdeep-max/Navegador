import SwiftUI

struct TabsView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(browser.tabs) { tab in
                Button {
                    browser.select(tab)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(tab.displayTitle).lineLimit(1)
                            if let host = tab.url?.host() {
                                Text(host).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if tab.id == browser.selectedID {
                            Image(systemName: "checkmark").foregroundStyle(.tint).accessibilityLabel("Actual")
                        }
                    }
                }
                .foregroundStyle(.primary)
                .swipeActions { Button("Cerrar", role: .destructive) { browser.close(tab) } }
            }
            .navigationTitle("Pestañas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Nueva pestaña", systemImage: "plus") {
                        browser.newTab()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } }
            }
        }
    }
}
