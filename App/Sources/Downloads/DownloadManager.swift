import SwiftUI
import UniformTypeIdentifiers

/// Descargas del iPhone que van directas a la carpeta Samba de su PC (la misma que usa el escritorio).
/// La carpeta se elige una vez en la app Archivos (Conectarse al servidor → smb://…) y se recuerda con un marcador.
@MainActor
@Observable
final class DownloadManager: NSObject {
    static let shared = DownloadManager()

    struct Job: Identifiable {
        enum Stage: Equatable { case downloading, copying, done, failed(String), cancelled }
        let id = UUID()
        let title: String
        let fileName: String
        let subfolder: String?
        var received: Int64 = 0
        var total: Int64 = 0
        var stage: Stage = .downloading
        var progress: Double { total > 0 ? Double(received) / Double(total) : 0 }
    }

    private(set) var jobs: [Job] = []
    private(set) var folderName: String? = UserDefaults.standard.string(forKey: "downloads.folderName")
    @ObservationIgnored private var tasks: [Int: UUID] = [:]
    @ObservationIgnored private var urlTasks: [UUID: URLSessionDownloadTask] = [:]
    @ObservationIgnored private var _session: URLSession?
    private var session: URLSession {
        if let s = _session { return s }
        let s = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        _session = s
        return s
    }

    var hasFolder: Bool { UserDefaults.standard.data(forKey: "downloads.bookmark") != nil }
    var active: Int { jobs.filter { $0.stage == .downloading || $0.stage == .copying }.count }

    // MARK: Carpeta

    func setFolder(_ url: URL) throws {
        guard url.startAccessingSecurityScopedResource() else { throw err("No se pudo acceder a esa carpeta.") }
        defer { url.stopAccessingSecurityScopedResource() }
        let data = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        UserDefaults.standard.set(data, forKey: "downloads.bookmark")
        UserDefaults.standard.set(url.lastPathComponent, forKey: "downloads.folderName")
        folderName = url.lastPathComponent
    }

    private func resolveFolder() throws -> URL {
        guard let data = UserDefaults.standard.data(forKey: "downloads.bookmark") else {
            throw err("Elija primero la carpeta de importación de su PC en Ajustes › Descargas.")
        }
        var stale = false
        let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
        if stale, let fresh = try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil) {
            UserDefaults.standard.set(fresh, forKey: "downloads.bookmark")
        }
        return url
    }

    private func err(_ s: String) -> NSError { NSError(domain: "Descargas", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }

    static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        return s.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    static func fileName(title: String, url: URL) -> String {
        var ext = url.pathExtension.lowercased()
        if ext.isEmpty || ext.count > 5 || ext == "php" { ext = "mp4" }
        return safeName(title) + "." + ext
    }

    // MARK: Descargar

    /// Empieza una descarga. `subfolder` p. ej. "Anime/Frieren" o "Películas/Dune".
    func download(url: URL, title: String, subfolder: String? = nil, headers: [String: String] = [:]) throws {
        _ = try resolveFolder()
        if url.pathExtension.lowercased() == "m3u8" || url.absoluteString.contains(".m3u8") {
            throw err("Este vídeo viene por trozos (HLS) y no se puede descargar como archivo. Elija otro servidor.")
        }
        if url.scheme == "stremio" { throw err("Elija primero un stream para poder descargarlo.") }
        var req = URLRequest(url: url)
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        let job = Job(title: title, fileName: Self.fileName(title: title, url: url), subfolder: subfolder.map(Self.safeName2))
        jobs.insert(job, at: 0)
        let task = session.downloadTask(with: req)
        tasks[task.taskIdentifier] = job.id
        urlTasks[job.id] = task
        task.resume()
    }

    private static func safeName2(_ path: String) -> String {
        path.split(separator: "/").map { safeName(String($0)) }.joined(separator: "/")
    }

    func cancel(_ id: UUID) {
        urlTasks[id]?.cancel()
        update(id) { $0.stage = .cancelled }
    }

    func clearFinished() {
        jobs.removeAll { if case .downloading = $0.stage { return false }; if case .copying = $0.stage { return false }; return true }
    }

    private func update(_ id: UUID, _ f: (inout Job) -> Void) {
        guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
        f(&jobs[i])
    }

    fileprivate func progress(task: Int, received: Int64, total: Int64) {
        guard let id = tasks[task] else { return }
        update(id) { $0.received = received; $0.total = total }
    }

    fileprivate func finished(task: Int, tempFile: URL?, error: String?) {
        guard let id = tasks.removeValue(forKey: task) else { return }
        urlTasks[id] = nil
        guard let job = jobs.first(where: { $0.id == id }), job.stage != .cancelled else { return }
        guard let tempFile else { update(id) { $0.stage = .failed(error ?? "Falló la descarga.") }; return }
        update(id) { $0.stage = .copying }
        Task.detached(priority: .utility) {
            do {
                let folder = try await MainActor.run { try self.resolveFolder() }
                guard folder.startAccessingSecurityScopedResource() else { throw NSError(domain: "Descargas", code: 2, userInfo: [NSLocalizedDescriptionKey: "No se pudo abrir la carpeta de su PC. ¿Está conectado a su red?"]) }
                defer { folder.stopAccessingSecurityScopedResource() }
                var dest = folder
                if let sub = job.subfolder, !sub.isEmpty { dest = folder.appendingPathComponent(sub, isDirectory: true) }
                try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
                var target = dest.appendingPathComponent(job.fileName)
                var n = 2
                while FileManager.default.fileExists(atPath: target.path) {
                    let base = (job.fileName as NSString).deletingPathExtension
                    let ext = (job.fileName as NSString).pathExtension
                    target = dest.appendingPathComponent("\(base) (\(n)).\(ext)")
                    n += 1
                }
                let coordinator = NSFileCoordinator()
                var coordError: NSError?
                var copyError: Error?
                coordinator.coordinate(writingItemAt: target, options: .forReplacing, error: &coordError) { url in
                    do { try FileManager.default.copyItem(at: tempFile, to: url) } catch { copyError = error }
                }
                try? FileManager.default.removeItem(at: tempFile)
                if let e = coordError ?? copyError { throw e }
                await MainActor.run { self.update(id) { $0.stage = .done } }
                await JellyfinRefresher.refreshAll()
            } catch {
                await MainActor.run { self.update(id) { $0.stage = .failed(error.localizedDescription) } }
            }
        }
    }
}

extension DownloadManager: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let id = downloadTask.taskIdentifier
        Task { @MainActor in self.progress(task: id, received: totalBytesWritten, total: totalBytesExpectedToWrite) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // El archivo temporal se borra al volver: se mueve antes a un sitio propio.
        let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let ok = (try? FileManager.default.moveItem(at: location, to: keep)) != nil
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        let id = downloadTask.taskIdentifier
        Task { @MainActor in
            if ok && (200..<300).contains(status) { self.finished(task: id, tempFile: keep, error: nil) }
            else { try? FileManager.default.removeItem(at: keep); self.finished(task: id, tempFile: nil, error: "El servidor respondió \(status).") }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let id = task.taskIdentifier
        Task { @MainActor in self.finished(task: id, tempFile: nil, error: error.localizedDescription) }
    }
}

/// Pide a Jellyfin que vuelva a escanear la biblioteca tras una descarga.
enum JellyfinRefresher {
    static func refreshAll() async {
        let configs = (Store.load([SourceConfig].self, key: Store.Keys.sources) ?? []).filter { $0.kind == .jellyfin }
        for c in configs {
            guard let src = try? JellyfinSource(config: c, password: Keychain.get(c.passwordKey) ?? "") else { continue }
            await src.refreshLibrary()
        }
    }
}

// MARK: - Pantallas

/// Selector de la carpeta de su PC (en la app Archivos).
struct FolderPicker: UIViewControllerRepresentable {
    var onPick: (URL) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let p = UIDocumentPickerViewController(forOpeningContentTypes: [.folder])
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) { if let u = urls.first { onPick(u) } }
    }
}

struct DownloadsScreen: View {
    @State private var dm = DownloadManager.shared
    @State private var picking = false
    @State private var error: String?

    var body: some View {
        List {
            Section {
                Button { picking = true } label: {
                    HStack {
                        Label("Carpeta de su PC", systemImage: "externaldrive.connected.to.line.below")
                        Spacer()
                        Text(dm.folderName ?? "Elegir…").foregroundStyle(.secondary)
                    }
                }
                if let error { Text(error).font(.caption).foregroundStyle(.orange) }
            } footer: {
                Text("Primero, en la app Archivos: ⋯ › Conectarse al servidor › smb://192.168.1.10 (o la IP de su PC) e inicie sesión. Luego elija aquí su carpeta de importación. Lo que descargue irá ahí y Jellyfin lo organizará; si tiene Jellyfin añadido como fuente, se le avisa para que lo escanee.")
            }
            Section("Descargas") {
                if dm.jobs.isEmpty {
                    Text("Use el botón de descarga en cualquier ficha.").foregroundStyle(.secondary)
                }
                ForEach(dm.jobs) { job in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(job.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Spacer()
                            switch job.stage {
                            case .downloading: Button { dm.cancel(job.id) } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless)
                            case .copying: ProgressView()
                            case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                            case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                            case .cancelled: Image(systemName: "minus.circle").foregroundStyle(.secondary)
                            }
                        }
                        switch job.stage {
                        case .downloading:
                            ProgressView(value: job.progress).tint(Theme.accent)
                            Text(job.total > 0 ? "\(ByteCountFormatter.string(fromByteCount: job.received, countStyle: .file)) de \(ByteCountFormatter.string(fromByteCount: job.total, countStyle: .file))" : "Descargando…")
                                .font(.caption).foregroundStyle(.secondary)
                        case .copying: Text("Copiando a su PC…").font(.caption).foregroundStyle(.secondary)
                        case .done: Text("En el PC\(job.subfolder.map { " · \($0)" } ?? "")").font(.caption).foregroundStyle(.secondary)
                        case .failed(let m): Text(m).font(.caption).foregroundStyle(.orange)
                        case .cancelled: Text("Cancelada").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .navigationTitle("Descargas")
        .toolbar { if !dm.jobs.isEmpty { Button("Limpiar") { dm.clearFinished() } } }
        .sheet(isPresented: $picking) {
            FolderPicker { url in
                do { try dm.setFolder(url); error = nil } catch { self.error = error.localizedDescription }
            }
        }
        .animation(.smooth, value: dm.jobs.count)
    }
}

/// Botón de descarga reutilizable (con aviso si falla).
struct DownloadButton: View {
    let url: URL?
    let title: String
    var subfolder: String?
    var headers: [String: String] = [:]
    var compact = false
    @State private var message: String?

    var body: some View {
        Button {
            guard let url else { return }
            do {
                try DownloadManager.shared.download(url: url, title: title, subfolder: subfolder, headers: headers)
                message = "Descargando «\(title)» a su PC. Lo puede seguir en Ajustes › Descargas."
            } catch { message = error.localizedDescription }
        } label: {
            if compact { Image(systemName: "arrow.down.circle") } else { Label("Descargar a su PC", systemImage: "arrow.down.circle") }
        }
        .disabled(url == nil)
        .alert("Descargas", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }
}
