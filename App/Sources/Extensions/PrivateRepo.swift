import Foundation
import SwiftUI

/// Repositorio privado de GitHub con las extensiones (formato Mangayomi JS).
/// La app no trae fuentes dentro: se descargan de aquí con un token de solo lectura y se guardan en el iPhone.
@MainActor
@Observable
final class PrivateRepo {
    static let shared = PrivateRepo()

    var url: String { didSet { UserDefaults.standard.set(url, forKey: "privrepo.url") } }
    private(set) var hasToken: Bool
    private(set) var syncing = false
    private(set) var status = ""
    private(set) var lastSync: Date?

    private static let tokenKey = "privrepo.token"
    nonisolated static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ext-repo", isDirectory: true)
    }
    private var manifestURL: URL { Self.folder.appendingPathComponent("manifest.json") }

    private init() {
        url = UserDefaults.standard.string(forKey: "privrepo.url") ?? ""
        hasToken = Keychain.get(Self.tokenKey) != nil
        lastSync = UserDefaults.standard.object(forKey: "privrepo.last") as? Date
    }

    var configured: Bool { !url.isEmpty && hasToken }

    func setToken(_ t: String) {
        let v = t.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { Keychain.delete(Self.tokenKey) } else { Keychain.set(v, for: Self.tokenKey) }
        hasToken = !v.isEmpty
    }

    func disconnect() {
        Keychain.delete(Self.tokenKey)
        hasToken = false
        url = ""
        try? FileManager.default.removeItem(at: Self.folder)
        status = ""
        ExtensionHub.shared.reload()
    }

    /// Al abrir la app, como mucho una vez cada 6 horas.
    func autoSync() async {
        guard configured else { return }
        if let lastSync, Date().timeIntervalSince(lastSync) < 6 * 3600 { return }
        await sync()
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    func sync() async {
        guard !syncing else { return }
        guard let token = Keychain.get(Self.tokenKey), let target = Self.parse(url) else {
            status = "Falta la dirección del repositorio o el token."
            return
        }
        syncing = true
        status = "Buscando extensiones…"
        defer { syncing = false }
        do {
            let changed = try await download(target, token: token)
            lastSync = Date()
            UserDefaults.standard.set(lastSync, forKey: "privrepo.last")
            ExtensionHub.shared.reload()
            let n = ExtensionHub.shared.builtins.count
            status = changed == 0 ? "Todo al día · \(n) extensiones" : "\(changed) archivos actualizados · \(n) extensiones"
        } catch {
            status = error.localizedDescription
        }
    }

    // MARK: - GitHub

    struct Target { let owner: String, repo: String, ref: String?, path: String }

    /// Acepta https://github.com/dueño/repo, …/tree/rama/carpeta o dueño/repo.
    nonisolated static func parse(_ raw: String) -> Target? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for p in ["https://", "http://", "www.", "github.com/"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        if s.hasPrefix("github.com/") { s.removeFirst("github.com/".count) }
        if s.hasSuffix(".git") { s.removeLast(4) }
        let parts = s.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        var ref: String?
        var path = ""
        if parts.count >= 4, parts[2] == "tree" {
            ref = parts[3]
            path = parts.dropFirst(4).joined(separator: "/")
        }
        return Target(owner: parts[0], repo: parts[1], ref: ref, path: path)
    }

    private func api(_ path: String, token: String, raw: Bool = false) async throws -> Data {
        var req = URLRequest(url: URL(string: "https://api.github.com/" + path)!)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue(raw ? "application/vnd.github.raw+json" : "application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue("JustWatch", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: return data
        case 401: throw Failure(message: "GitHub rechazó el token (401). Revise que no haya caducado.")
        case 403: throw Failure(message: "El token no tiene permiso de lectura del contenido (403).")
        case 404: throw Failure(message: "No encontré el repositorio (404). Revise la dirección y que el token tenga acceso a él.")
        default: throw Failure(message: "GitHub respondió \(code).")
        }
    }

    /// Descarga solo lo que cambió (compara el sha de cada archivo). Devuelve cuántos archivos bajó.
    private func download(_ t: Target, token: String) async throws -> Int {
        var ref = t.ref
        if ref == nil {
            let info = try JSONSerialization.jsonObject(with: try await api("repos/\(t.owner)/\(t.repo)", token: token)) as? [String: Any]
            ref = info?["default_branch"] as? String ?? "main"
        }
        let treeData = try await api("repos/\(t.owner)/\(t.repo)/git/trees/\(ref!)?recursive=1", token: token)
        let tree = (try JSONSerialization.jsonObject(with: treeData) as? [String: Any])?["tree"] as? [[String: Any]] ?? []
        let prefix = t.path.isEmpty ? "" : t.path.hasSuffix("/") ? t.path : t.path + "/"
        let blobs = tree.compactMap { e -> (String, String)? in
            guard e["type"] as? String == "blob", let p = e["path"] as? String, let sha = e["sha"] as? String, p.hasPrefix(prefix) else { return nil }
            return (p, sha)
        }
        // La carpeta base es la que contiene anime/, jav/ o manga/ con archivos .js.
        let pattern = try NSRegularExpression(pattern: #"^(.*?)(anime|jav|manga)/[^/]+\.js$"#)
        var base: String?
        for (p, _) in blobs {
            if let m = pattern.firstMatch(in: p, range: NSRange(p.startIndex..., in: p)), let r = Range(m.range(at: 1), in: p) {
                base = String(p[r]); break
            }
        }
        guard let base else { throw Failure(message: "No encontré carpetas anime/, jav/ o manga/ con extensiones .js en ese repositorio.") }
        let wanted = blobs.filter { p, _ in
            guard p.hasPrefix(base) else { return false }
            let rel = String(p.dropFirst(base.count))
            return rel == "_shared.js" || (rel.hasSuffix(".js") && rel.split(separator: "/").count == 2 && ["anime", "jav", "manga"].contains(String(rel.split(separator: "/")[0])))
        }
        guard !wanted.isEmpty else { throw Failure(message: "El repositorio no tiene extensiones.") }

        let fm = FileManager.default
        var manifest = (try? JSONDecoder().decode([String: String].self, from: Data(contentsOf: manifestURL))) ?? [:]
        try fm.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        var changed = 0
        var keep = Set<String>()
        for (p, sha) in wanted {
            let rel = String(p.dropFirst(base.count))
            keep.insert(rel)
            let dest = Self.folder.appendingPathComponent(rel)
            if manifest[rel] == sha, fm.fileExists(atPath: dest.path) { continue }
            status = "Descargando \(rel)…"
            let encoded = p.split(separator: "/").map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }.joined(separator: "/")
            let data = try await api("repos/\(t.owner)/\(t.repo)/contents/\(encoded)?ref=\(ref!)", token: token, raw: true)
            try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: dest, options: .atomic)
            manifest[rel] = sha
            changed += 1
        }
        // Borra las que ya no están en el repositorio.
        for rel in manifest.keys where !keep.contains(rel) {
            try? fm.removeItem(at: Self.folder.appendingPathComponent(rel))
            manifest[rel] = nil
            changed += 1
        }
        try JSONEncoder().encode(manifest).write(to: manifestURL, options: .atomic)
        return changed
    }
}

/// Ajustes › Extensiones: repo privado + token.
struct PrivateRepoSection: View {
    @State private var repo = PrivateRepo.shared
    @State private var hub = ExtensionHub.shared
    @State private var token = ""
    @State private var confirmDisconnect = false

    var body: some View {
        Section {
            TextField("https://github.com/usuario/repo", text: $repo.url)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            if repo.hasToken {
                Label("Token guardado en el llavero", systemImage: "key.fill").foregroundStyle(.secondary)
            } else {
                SecureField("Token de GitHub (solo lectura)", text: $token)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Button {
                if !token.isEmpty { repo.setToken(token); token = "" }
                Task { await repo.sync() }
            } label: {
                HStack {
                    Label(hub.builtins.isEmpty ? "Conectar y descargar" : "Buscar actualizaciones", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if repo.syncing { ProgressView() }
                }
            }
            .disabled(repo.syncing || repo.url.isEmpty || (!repo.hasToken && token.isEmpty))
            if !repo.status.isEmpty {
                Text(repo.status).font(.footnote).foregroundStyle(.secondary)
            }
            if !hub.builtins.isEmpty {
                ForEach(hub.builtins) { e in
                    HStack {
                        Text(e.name)
                        Spacer()
                        Text("v\(e.version)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if repo.hasToken || !hub.builtins.isEmpty {
                Button("Desconectar y borrar extensiones", role: .destructive) { confirmDisconnect = true }
            }
        } header: {
            Text("Extensiones")
        } footer: {
            Text("Pegue la dirección de su repositorio privado de extensiones y un token de GitHub de solo lectura. Se actualizan solas al abrir la app. El filtro de contenido con menores siempre está activo.")
        }
        .confirmationDialog("¿Borrar las extensiones descargadas y el token?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Desconectar", role: .destructive) { repo.disconnect() }
        }
    }
}
