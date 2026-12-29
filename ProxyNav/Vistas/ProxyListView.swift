import SwiftUI

struct ProxyListView: View {
    private enum Check {
        case running, ok(ConnectionTester.Result), failed(String)
    }
    private enum Sheet: Identifiable {
        case edit(ProxyProfile), importList
        var id: String {
            switch self {
            case .edit(let profile): return profile.id.uuidString
            case .importList: return "import"
            }
        }
    }

    @Environment(BrowserModel.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var checks: [UUID?: Check] = [:]
    @State private var sheet: Sheet?

    var body: some View {
        NavigationStack {
            List {
                Section { row(nil) }
                Section {
                    ForEach(browser.proxies.profiles) { profile in
                        row(profile)
                            .swipeActions {
                                if profile.id != browser.proxies.activeID {
                                    Button("Eliminar", role: .destructive) { browser.proxies.delete(profile) }
                                }
                                Button("Editar") { sheet = .edit(profile) }
                            }
                    }
                    Button("Añadir proxy", systemImage: "plus") { sheet = .edit(ProxyProfile()) }
                    Button("Importar lista", systemImage: "square.and.arrow.down") { sheet = .importList }
                } header: {
                    Text("Mis proxys")
                } footer: {
                    Text("Toca uno para usarlo; desliza para editarlo. «Probar» muestra la IP con la que te ven los sitios.")
                }
            }
            .navigationTitle("Proxys")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Listo") { dismiss() } } }
            .sheet(item: $sheet) { sheet in
                switch sheet {
                case .edit(let profile): ProxyEditor(profile: profile) { checks[$0] = nil }
                case .importList: ImportView()
                }
            }
        }
    }

    private func row(_ profile: ProxyProfile?) -> some View {
        let selected = browser.proxies.active?.id == profile?.id
        return HStack {
            Button { browser.activate(profile) } label: {
                HStack {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(selected ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile?.title ?? "Conexión directa").lineLimit(1)
                        Text(profile.map { "\($0.kind.label) · \($0.host):\(String($0.port))" } ?? "Sin proxy: se ve tu IP real")
                            .font(.caption).foregroundStyle(.secondary)
                        status(checks[profile?.id])
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])

            if case .running = checks[profile?.id] {
                ProgressView()
            } else {
                Button("Probar") { test(profile) }.buttonStyle(.bordered).font(.callout)
            }
        }
    }

    @ViewBuilder private func status(_ check: Check?) -> some View {
        switch check {
        case .ok(let result):
            Text("\(result.ip) · \(result.country) · \(result.milliseconds) ms").font(.caption).foregroundStyle(.green)
        case .failed(let message):
            Text(message).font(.caption).foregroundStyle(.red)
        case .running, nil:
            EmptyView()
        }
    }

    private func test(_ profile: ProxyProfile?) {
        let route = browser.proxies.route(for: profile)
        checks[profile?.id] = .running
        Task {
            do { checks[profile?.id] = .ok(try await ConnectionTester.check(route)) }
            catch { checks[profile?.id] = .failed(error.localizedDescription) }
        }
    }
}

private struct ProxyEditor: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var profile: ProxyProfile
    @State private var port: String
    @State private var password: String
    private let onSave: (UUID) -> Void

    init(profile: ProxyProfile, onSave: @escaping (UUID) -> Void) {
        _profile = State(initialValue: profile)
        _port = State(initialValue: profile.host.isEmpty ? "" : String(profile.port))
        _password = State(initialValue: Keychain.password(for: profile.id))
        self.onSave = onSave
    }

    private var result: ProxyProfile? {
        var copy = profile
        copy.host = copy.host.trimmingCharacters(in: .whitespaces)
        copy.port = Int(port) ?? 0
        return copy.isValid ? copy : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Nombre (opcional)", text: $profile.name)
                    Picker("Tipo", selection: $profile.kind) {
                        ForEach(ProxyProfile.Kind.allCases) { Text($0.label).tag($0) }
                    }
                } footer: {
                    if profile.kind == .https {
                        Text("Solo si la conexión con el propio proxy va cifrada. Si tu proveedor dice «HTTP/HTTPS», casi siempre es HTTP.")
                    }
                }
                Section("Servidor") {
                    TextField("Dirección o IP", text: $profile.host).keyboardType(.URL)
                    TextField("Puerto", text: $port).keyboardType(.numberPad)
                }
                Section("Acceso (opcional)") {
                    TextField("Usuario", text: $profile.username)
                    SecureField("Contraseña", text: $password)
                }
            }
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("Proxy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Guardar") {
                        guard let result else { return }
                        browser.save(result, password: password)
                        onSave(result.id)
                        dismiss()
                    }
                    .disabled(result == nil)
                }
            }
        }
    }
}

private struct ImportView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var kind: ProxyProfile.Kind = .http

    private var found: [(profile: ProxyProfile, password: String)] {
        text.components(separatedBy: .newlines).compactMap { ProxyProfile.parse($0, defaultKind: kind) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .font(.callout.monospaced())
                        .frame(minHeight: 180)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityLabel("Lista de proxys")
                } header: {
                    Text("Un proxy por línea")
                } footer: {
                    Text("Formatos: host:puerto, host:puerto:usuario:clave o socks5://usuario:clave@host:puerto")
                }
                Picker("Tipo si no se indica", selection: $kind) {
                    ForEach(ProxyProfile.Kind.allCases) { Text($0.label).tag($0) }
                }
            }
            .navigationTitle("Importar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Importar (\(found.count))") {
                        found.forEach { browser.save($0.profile, password: $0.password) }
                        dismiss()
                    }
                    .disabled(found.isEmpty)
                }
            }
        }
    }
}
