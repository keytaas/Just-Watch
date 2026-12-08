import SwiftUI

struct SourceFormView: View {
    let kind: SourceKind
    var onDone: () -> Void

    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var server = ""
    @State private var username = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var userAgent = ""
    @State private var liveFormat = "m3u8"
    @State private var phase: Phase = .idle

    enum Phase: Equatable {
        case idle, testing, success(String), failure(String)
    }

    private var canSubmit: Bool {
        guard !server.trimmingCharacters(in: .whitespaces).isEmpty || WebDAVSource.defaultServer(for: kind) != nil else { return false }
        switch kind {
        case .xtream: return !username.isEmpty && !password.isEmpty
        case .putio, .torbox: return !username.isEmpty && !password.isEmpty
        case .jellyfin: return !password.isEmpty
        default: return true
        }
    }

    private var serverPlaceholder: String {
        switch kind {
        case .xtream: "Servidor  (ej. http://servidor.com:8080)"
        case .jellyfin: "Servidor  (ej. http://192.168.1.10:8096)"
        case .putio: "Servidor (vacío = https://webdav.put.io)"
        case .torbox: "Servidor (vacío = https://webdav.torbox.app)"
        default: "Dirección WebDAV (https://…)"
        }
    }
    private var userPlaceholder: String {
        switch kind {
        case .jellyfin: "Usuario (vacío si usa clave de API)"
        case .torbox: "Correo de TorBox"
        case .xtream, .putio: "Usuario"
        default: "Usuario (opcional)"
        }
    }
    private var passwordPlaceholder: String { kind == .jellyfin ? "Contraseña o clave de API" : "Contraseña" }
    private var hint: String? {
        switch kind {
        case .jellyfin: "Verá sus bibliotecas en sus apartados y cada lista de Jellyfin (como la de MeTube) como categoría y en Música › Listas."
        case .stremio: "Los catálogos aparecen en Películas y Series. Al reproducir, se piden los streams a todos sus add-ons de Stremio (p. ej. uno configurado con TorBox o Put.io)."
        case .putio, .torbox, .webdav: "Cada carpeta principal se vuelve una categoría con todos sus vídeos."
        default: nil
        }
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: kind.icon)
                        .font(.title2)
                        .frame(width: 52, height: 52)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind.title).font(.headline)
                        Text(kind.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)
            }

            Section {
                TextField("Nombre (opcional)", text: $name)
                if kind == .m3u || kind == .stremio {
                    TextField(kind == .m3u ? "URL de la lista (.m3u / .m3u8)" : "URL del add-on (…/manifest.json)", text: $server, axis: .vertical)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } else {
                    TextField(serverPlaceholder, text: $server)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField(userPlaceholder, text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    HStack {
                        Group {
                            if showPassword { TextField(passwordPlaceholder, text: $password) }
                            else { SecureField(passwordPlaceholder, text: $password) }
                        }
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        Button { showPassword.toggle() } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .contentTransition(.symbolEffect(.replace))
                        }
                        .buttonStyle(.borderless)
                    }
                }
            } footer: {
                if let hint { Text(hint) }
            }

            Section {
                if kind == .xtream {
                    Picker("Formato TV en vivo", selection: $liveFormat) {
                        Text("HLS (.m3u8)").tag("m3u8")
                        Text("MPEG-TS (.ts)").tag("ts")
                    }
                }
                TextField("User-Agent (opcional)", text: $userAgent)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            } header: {
                Text("Avanzado")
            } footer: {
                Text("Usa HLS para la TV en vivo con el reproductor de iOS. Cambia el User-Agent solo si tu proveedor lo pide.")
            }

            Section {
                Button(action: submit) {
                    HStack {
                        Spacer()
                        switch phase {
                        case .testing:
                            ProgressView().tint(.white)
                            Text("Conectando…")
                        case .success:
                            Image(systemName: "checkmark.circle.fill").symbolEffect(.bounce, value: phase)
                            Text("¡Conectado!")
                        default:
                            Text("Probar y guardar")
                        }
                        Spacer()
                    }
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.vertical, 6)
                }
                .disabled(!canSubmit || phase == .testing)
                .listRowBackground(
                    Group {
                        if case .success = phase { Color.green.opacity(0.8) } else { Theme.gradient.opacity(canSubmit ? 1 : 0.4) }
                    }
                )

                switch phase {
                case .failure(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.subheadline)
                        .transition(.move(edge: .top).combined(with: .opacity))
                case .success(let info):
                    if !info.isEmpty {
                        Text(info).font(.subheadline).foregroundStyle(.secondary)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                default:
                    EmptyView()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .animation(.snappySpring, value: phase)
        .sensoryFeedback(trigger: phase) { _, new in
            switch new {
            case .success: return .success
            case .failure: return .error
            default: return nil
            }
        }
    }

    private func submit() {
        var extra: [String: String] = [:]
        if !userAgent.isEmpty { extra["userAgent"] = userAgent }
        if kind == .xtream { extra["liveFormat"] = liveFormat }
        var trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedServer.isEmpty, let d = WebDAVSource.defaultServer(for: kind) { trimmedServer = d }
        let config = SourceConfig(kind: kind,
                                  name: name.isEmpty ? (URL(string: trimmedServer)?.host ?? kind.title) : name,
                                  serverURL: trimmedServer,
                                  username: username.trimmingCharacters(in: .whitespaces),
                                  extra: extra)
        phase = .testing
        Task {
            do {
                let info = try await model.addSource(config, password: password)
                phase = .success(Self.describe(info))
                try? await Task.sleep(for: .milliseconds(1100))
                onDone()
            } catch {
                phase = .failure(error.localizedDescription)
            }
        }
    }

    private static func describe(_ info: AccountInfo?) -> String {
        guard let info else { return "" }
        var parts: [String] = []
        if let status = info.status { parts.append("Estado: \(status)") }
        if let exp = info.expiresAt { parts.append("Vence: \(exp.formatted(date: .abbreviated, time: .omitted))") }
        if let maxC = info.maxConnections { parts.append("Conexiones: \(info.activeConnections ?? 0)/\(maxC)") }
        return parts.joined(separator: " · ")
    }
}
