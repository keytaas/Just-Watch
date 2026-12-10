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
        var fileName: String
        let subfolder: String?
        /// Origen, por si la respuesta resulta ser una lista HLS y hay que bajar sus trozos.
        var url: URL? = nil
        var headers: [String: String] = [:]
        /// Descarga HLS: received/total cuentan trozos, no bytes.
        var hls = false
        /// Nombre exacto (p. ej. "Episodio 3.mp4" para JustSet): reemplaza en vez de numerar copias.
        var exactName = false
        var meta: SeriesMeta? = nil
        var metaFolder: String? = nil
        /// Si va al propio iPhone (Descargados) en vez de al servidor.
        var offline: OfflineStore.Target? = nil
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

    nonisolated static func safeName(_ s: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
        return s.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
    }

    static func fileName(title: String, url: URL) -> String {
        var ext = url.pathExtension.lowercased()
        if ext.isEmpty || ext.count > 5 || ext == "php" { ext = "mp4" }
        return safeName(title) + "." + ext
    }

    // MARK: JustSet

    /// Ficha de la serie: JustSet la usa para la portada (cover.jpg) y la sinopsis (metadata.json).
    struct SeriesMeta: Sendable {
        var name: String
        var imageUrl: URL?
        var description: String = ""
        var genres: [String] = []
        var imageHeaders: [String: String] = [:]
    }

    /// Rutas que JustSet ordena (dentro de Importar):
    /// JustWatch/Anime/<JustWatch|JustWatch Hentai>/<Serie>[/Season T]/Episodio N.mp4,
    /// JustWatch/Series/<Serie>/Season T/Episodio N.mp4, JustWatch/Películas/<T>/<T>.mp4 y JustWatch/JAV/<T>/<T>.mp4.
    enum JustSet {
        case anime(series: String, adult: Bool, season: Int?)
        case series(series: String, season: Int)
        case movie(title: String)
        case jav(title: String)

        var folder: String {
            switch self {
            case .anime(let s, let adult, let season):
                return "JustWatch/Anime/\(adult ? "JustWatch Hentai" : "JustWatch")/\(DownloadManager.safeName(s))" + (season.map { "/Season \($0)" } ?? "")
            case .series(let s, let season): return "JustWatch/Series/\(DownloadManager.safeName(s))/Season \(season)"
            case .movie(let t): return "JustWatch/Películas/\(DownloadManager.safeName(t))"
            case .jav(let t): return "JustWatch/JAV/\(DownloadManager.safeName(t))"
            }
        }
        /// La ficha va en la carpeta de la serie (no en la de temporada).
        var metaFolder: String {
            switch self {
            case .anime(let s, let adult, _): return JustSet.anime(series: s, adult: adult, season: nil).folder
            case .series(let s, _): return "JustWatch/Series/\(DownloadManager.safeName(s))"
            default: return folder
            }
        }
    }

    /// Número de episodio de un nombre ("Episodio 12", "Cap. 7", "12.5"…). Nil si no hay.
    nonisolated static func episodeNumber(_ name: String) -> String? {
        let patterns = [#"(?:ep(?:isod(?:e|io))?|cap(?:[ií]tulo)?|#)\s*\.?\s*(\d+(?:[.,]\d+)?)"#, #"(\d+(?:[.,]\d+)?)(?!.*\d)"#]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive),
                  let m = re.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
                  let r = Range(m.range(at: 1), in: name) else { continue }
            var n = name[r].replacingOccurrences(of: ",", with: ".")
            while n.count > 1 && n.hasPrefix("0") && !n.hasPrefix("0.") { n.removeFirst() }
            return n
        }
        return nil
    }

    /// Descarga con el formato de JustSet. `episode` es el nombre del capítulo (para series y anime).
    func downloadJustSet(url: URL, kind: JustSet, episode: String? = nil, meta: SeriesMeta, headers: [String: String] = [:],
                         dest: DownloadDest = .server, source: String = "Just-Play") throws {
        var ext = url.pathExtension.lowercased()
        if !["mp4", "mkv"].contains(ext) { ext = "mp4" }
        let file: String
        let title: String
        switch kind {
        case .anime(let s, _, _), .series(let s, _):
            guard let ep = episode, let n = Self.episodeNumber(ep) else {
                throw err("No encontré el número de «\(episode ?? "")», así que JustSet no podría ordenarlo.")
            }
            file = "Episodio \(n).\(ext)"
            title = "\(s) · Episodio \(n)"
        case .movie(let t), .jav(let t):
            file = "\(Self.safeName(t)).\(ext)"
            title = t
        }
        var offline: OfflineStore.Target?
        if dest == .device {
            let adult: Bool
            let series: String
            switch kind {
            case .anime(let s, let a, _): series = s; adult = a
            case .series(let s, _): series = s; adult = false
            case .movie(let t): series = t; adult = false
            case .jav(let t): series = t; adult = true
            }
            offline = .init(title: series, source: source, isManga: false, adult: adult,
                            itemName: (file as NSString).deletingPathExtension, cover: meta.imageUrl, coverHeaders: meta.imageHeaders)
        }
        try start(url: url, title: title, fileName: file, subfolder: kind.folder, metaFolder: kind.metaFolder,
                  exactName: true, meta: meta, headers: headers, offline: offline)
    }

    // MARK: Manga

    /// Fuente tal como la entiende JustSet: si el nombre no dice "hentai" ni empieza por "hmanga", lo +18 se marca con " Hentai".
    nonisolated static func mangaSource(_ name: String, adult: Bool) -> String {
        let n = name.lowercased()
        if !adult || n.contains("hentai") || n.hasPrefix("hmanga") { return safeName(name) }
        return safeName(name) + " Hentai"
    }

    /// Descarga un capítulo de manga como .cbz en JustWatch/Manga/<Fuente>/<Título>/<Capítulo>.cbz.
    func downloadMangaChapter(source: String, adult: Bool, title: String, chapter: String, meta: SeriesMeta, dest: DownloadDest = .server,
                              pages: @escaping @Sendable () async throws -> [(URL, [String: String])]) throws {
        if dest == .device {
            downloadMangaChapterToDevice(.init(title: title, source: source, isManga: true, adult: adult, itemName: chapter,
                                               cover: meta.imageUrl, coverHeaders: meta.imageHeaders), pages: pages)
            return
        }
        _ = try resolveFolder()
        let folder = "JustWatch/Manga/\(Self.mangaSource(source, adult: adult))/\(Self.safeName(title))"
        let job = Job(title: "\(title) · \(chapter)", fileName: Self.safeName(chapter) + ".cbz", subfolder: folder,
                      exactName: true, meta: meta, metaFolder: folder)
        jobs.insert(job, at: 0)
        let id = job.id
        Task {
            do {
                let list = try await pages()
                guard !list.isEmpty else { throw err("El capítulo no tiene páginas.") }
                self.update(id) { $0.total = Int64(list.count) }
                var files: [(String, Data)] = []
                for (i, page) in list.enumerated() {
                    if self.jobs.first(where: { $0.id == id })?.stage == .cancelled { return }
                    var req = URLRequest(url: page.0)
                    page.1.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                    guard (200..<300).contains(code) else { throw self.err("La página \(i + 1) respondió \(code).") }
                    var ext = page.0.pathExtension.lowercased()
                    if !["jpg", "jpeg", "png", "webp", "gif", "avif"].contains(ext) { ext = "jpg" }
                    files.append((String(format: "%03d.%@", i + 1, ext), data))
                    self.update(id) { $0.received = Int64(i + 1) }
                }
                let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".cbz")
                try StoreZip.make(files).write(to: tmp)
                guard let job = self.jobs.first(where: { $0.id == id }), job.stage != .cancelled else { try? FileManager.default.removeItem(at: tmp); return }
                self.deliver(job, tempFile: tmp)
            } catch {
                self.update(id) { $0.stage = .failed(error.localizedDescription) }
            }
        }
    }

    /// Capítulo al propio iPhone: una carpeta de imágenes en Descargados, para leer sin internet.
    private func downloadMangaChapterToDevice(_ t: OfflineStore.Target, pages: @escaping @Sendable () async throws -> [(URL, [String: String])]) {
        var job = Job(title: "\(t.title) · \(t.itemName)", fileName: Self.safeName(t.itemName) + ".cbz", subfolder: nil)
        job.offline = t
        jobs.insert(job, at: 0)
        let id = job.id
        Task {
            let dir = OfflineStore.folder(for: t.key).appendingPathComponent(Self.safeName(t.itemName), isDirectory: true)
            let part = dir.deletingLastPathComponent().appendingPathComponent("." + dir.lastPathComponent + ".part", isDirectory: true)
            do {
                let list = try await pages()
                guard !list.isEmpty else { throw err("El capítulo no tiene páginas.") }
                self.update(id) { $0.total = Int64(list.count) }
                let fm = FileManager.default
                try? fm.removeItem(at: part)
                try fm.createDirectory(at: part, withIntermediateDirectories: true)
                var bytes: Int64 = 0
                for (i, page) in list.enumerated() {
                    if self.jobs.first(where: { $0.id == id })?.stage == .cancelled { try? fm.removeItem(at: part); return }
                    var req = URLRequest(url: page.0)
                    page.1.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
                    let (data, resp) = try await URLSession.shared.data(for: req)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                    guard (200..<300).contains(code) else { throw self.err("La página \(i + 1) respondió \(code).") }
                    var ext = page.0.pathExtension.lowercased()
                    if !["jpg", "jpeg", "png", "webp", "gif", "avif"].contains(ext) { ext = "jpg" }
                    try data.write(to: part.appendingPathComponent(String(format: "%03d.%@", i + 1, ext)))
                    bytes += Int64(data.count)
                    self.update(id) { $0.received = Int64(i + 1) }
                }
                try? fm.removeItem(at: dir)
                try fm.moveItem(at: part, to: dir)
                OfflineStore.shared.add(t, path: dir.lastPathComponent, isVideo: false, pages: list.count, bytes: bytes)
                self.update(id) { $0.stage = .done }
            } catch {
                try? FileManager.default.removeItem(at: part)
                self.update(id) { $0.stage = .failed(error.localizedDescription) }
            }
        }
    }

    // MARK: Descargar

    /// Empieza una descarga. `subfolder` p. ej. "Anime/Frieren" o "Películas/Dune".
    func download(url: URL, title: String, subfolder: String? = nil, headers: [String: String] = [:]) throws {
        _ = try resolveFolder()
        if url.scheme == "stremio" { throw err("Elija primero un stream para poder descargarlo.") }
        try start(url: url, title: title, fileName: Self.fileName(title: title, url: url), subfolder: subfolder, metaFolder: nil, exactName: false, meta: nil, headers: headers)
    }

    private func start(url: URL, title: String, fileName: String, subfolder: String?, metaFolder: String?, exactName: Bool, meta: SeriesMeta?, headers: [String: String], offline: OfflineStore.Target? = nil) throws {
        if offline == nil { _ = try resolveFolder() }
        if url.scheme == "stremio" { throw err("Elija primero un stream para poder descargarlo.") }
        var req = URLRequest(url: url)
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        var job = Job(title: title, fileName: fileName, subfolder: subfolder.map(Self.safeName2), exactName: exactName, meta: meta, metaFolder: metaFolder.map(Self.safeName2))
        job.url = url
        job.headers = headers
        job.offline = offline
        jobs.insert(job, at: 0)
        // HLS (.m3u8): se bajan los trozos y se unen en un archivo.
        if HLSDownloader.looksLikeHLS(url) {
            startHLS(job.id, url: url, headers: headers, playlist: nil)
            return
        }
        let task = session.downloadTask(with: req)
        tasks[task.taskIdentifier] = job.id
        urlTasks[job.id] = task
        task.resume()
    }

    private static func safeName2(_ path: String) -> String {
        path.split(separator: "/").map { safeName(String($0)) }.joined(separator: "/")
    }

    private func startHLS(_ id: UUID, url: URL, headers: [String: String], playlist: Data?) {
        update(id) { $0.stage = .downloading; $0.received = 0; $0.total = 0; $0.hls = true }
        Task {
            do {
                let out = try await HLSDownloader.download(url: url, headers: headers, firstPlaylist: playlist,
                    progress: { done, total in await MainActor.run { self.update(id) { $0.received = Int64(done); $0.total = Int64(total) } } },
                    cancelled: { await MainActor.run { self.jobs.first(where: { $0.id == id })?.stage == .cancelled } })
                guard let out else { return }
                guard var job = self.jobs.first(where: { $0.id == id }), job.stage != .cancelled else {
                    try? FileManager.default.removeItem(at: out.file); return
                }
                // Sin remuxar, los trozos MPEG-TS unidos son un .ts (Jellyfin lo reproduce tal cual).
                if out.isTS, (job.fileName as NSString).pathExtension.lowercased() != "ts" {
                    job.fileName = (job.fileName as NSString).deletingPathExtension + ".ts"
                    let name = job.fileName
                    self.update(id) { $0.fileName = name }
                }
                self.deliver(job, tempFile: out.file)
            } catch {
                self.update(id) { $0.stage = .failed(error.localizedDescription) }
            }
        }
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
        let head = (try? FileHandle(forReadingFrom: tempFile)).flatMap { h in defer { try? h.close() }; return try? h.read(upToCount: 64 * 1024) } ?? Data()
        // La URL no decía .m3u8 pero llegó una lista HLS: se bajan sus trozos.
        if HLSDownloader.isPlaylist(head), let url = job.url {
            try? FileManager.default.removeItem(at: tempFile)
            let full = head.count < 64 * 1024 ? head : nil
            startHLS(id, url: url, headers: job.headers, playlist: full)
            return
        }
        // Un vídeo que resulta ser texto (página de error, aviso) no se guarda.
        let ext = (job.fileName as NSString).pathExtension.lowercased()
        if ["mp4", "mkv", "ts", "m4v", "mov", "avi", "webm"].contains(ext), let e = HLSDownloader.validateVideo(at: tempFile) {
            try? FileManager.default.removeItem(at: tempFile)
            update(id) { $0.stage = .failed(e) }
            return
        }
        deliver(job, tempFile: tempFile)
    }

    /// Copia el archivo terminado a la carpeta de su PC (nombre oculto .part y renombrar) y escribe la ficha.
    private func deliver(_ job: Job, tempFile: URL) {
        let id = job.id
        if let t = job.offline {
            // Al propio iPhone: se mueve a Descargados.
            do {
                let dir = OfflineStore.folder(for: t.key)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let target = dir.appendingPathComponent(job.fileName)
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: tempFile, to: target)
                OfflineStore.shared.add(t, path: job.fileName, isVideo: true, pages: 0, bytes: OfflineStore.size(of: target))
                update(id) { $0.stage = .done }
            } catch {
                update(id) { $0.stage = .failed(error.localizedDescription) }
            }
            return
        }
        update(id) { $0.stage = .copying }
        Task.detached(priority: .utility) {
            do {
                let folder = try await MainActor.run { try self.resolveFolder() }
                guard folder.startAccessingSecurityScopedResource() else { throw NSError(domain: "Descargas", code: 2, userInfo: [NSLocalizedDescriptionKey: "No se pudo abrir la carpeta de su PC. ¿Está conectado a su red?"]) }
                defer { folder.stopAccessingSecurityScopedResource() }
                var dest = folder
                if let sub = job.subfolder, !sub.isEmpty { dest = folder.appendingPathComponent(sub, isDirectory: true) }
                try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
                let fm = FileManager.default
                var target = dest.appendingPathComponent(job.fileName)
                var n = 2
                while !job.exactName && fm.fileExists(atPath: target.path) {
                    let base = (job.fileName as NSString).deletingPathExtension
                    let ext = (job.fileName as NSString).pathExtension
                    target = dest.appendingPathComponent("\(base) (\(n)).\(ext)")
                    n += 1
                }
                let coordinator = NSFileCoordinator()
                var coordError: NSError?
                var copyError: Error?
                // Se copia con un nombre oculto ".Episodio N.mp4.part" y se renombra al terminar,
                // para que nadie (JustSet, Jellyfin) lea un archivo a medias.
                let part = dest.appendingPathComponent("." + target.lastPathComponent + ".part")
                try? fm.removeItem(at: part)
                coordinator.coordinate(writingItemAt: part, options: .forReplacing, error: &coordError) { url in
                    do { try fm.copyItem(at: tempFile, to: url) } catch { copyError = error }
                }
                try? fm.removeItem(at: tempFile)
                if let e = coordError ?? copyError { try? fm.removeItem(at: part); throw e }
                if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
                try fm.moveItem(at: part, to: target)
                if let meta = job.meta {
                    let metaDir = job.metaFolder.map { folder.appendingPathComponent($0, isDirectory: true) } ?? dest
                    await Self.writeSeriesFiles(meta, in: metaDir)
                }
                await MainActor.run { self.update(id) { $0.stage = .done } }
                // JustSet ya avisa a Jellyfin cuando lo mueve; solo se refresca si no es una descarga para JustSet.
                if job.meta == nil { await JellyfinRefresher.refreshAll() }
            } catch {
                await MainActor.run { self.update(id) { $0.stage = .failed(error.localizedDescription) } }
            }
        }
    }
}

extension DownloadManager {
    /// cover.jpg y metadata.json en la carpeta de la serie (solo si aún no están).
    nonisolated static func writeSeriesFiles(_ meta: SeriesMeta, in dir: URL) async {
        let fm = FileManager.default
        let json = dir.appendingPathComponent("metadata.json")
        if !fm.fileExists(atPath: json.path) {
            let dict: [String: Any] = ["name": meta.name, "imageUrl": meta.imageUrl?.absoluteString ?? "",
                                       "description": meta.description, "genre": meta.genres]
            if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .withoutEscapingSlashes]) {
                try? data.write(to: json, options: .atomic)
            }
        }
        let cover = dir.appendingPathComponent("cover.jpg")
        if let img = meta.imageUrl, !fm.fileExists(atPath: cover.path) {
            var req = URLRequest(url: img)
            meta.imageHeaders.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 0), data.count > 1000 {
                let tmp = dir.appendingPathComponent(".cover.jpg.part")
                if (try? data.write(to: tmp)) != nil { try? fm.moveItem(at: tmp, to: cover) }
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
            Section {
                NavigationLink { OfflineLibraryScreen() } label: {
                    Label("Descargados en este iPhone", systemImage: "iphone")
                }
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
                            Text(job.fileName.hasSuffix(".cbz") ? "Página \(job.received) de \(job.total)" : job.hls ? (job.total > 0 ? "Trozo \(job.received) de \(job.total)" : "Leyendo la lista HLS…") : job.total > 0 ? "\(ByteCountFormatter.string(fromByteCount: job.received, countStyle: .file)) de \(ByteCountFormatter.string(fromByteCount: job.total, countStyle: .file))" : "Descargando…")
                                .font(.caption).foregroundStyle(.secondary)
                        case .copying: Text("Copiando a su PC…").font(.caption).foregroundStyle(.secondary)
                        case .done: Text(job.offline != nil ? "En este iPhone · Descargados" : "En el PC\(job.subfolder.map { " · \($0)" } ?? "")").font(.caption).foregroundStyle(.secondary)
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
    /// Formato de JustSet (Importar/JustWatch/…); `episodeName` para series y anime.
    var justSet: DownloadManager.JustSet?
    var episodeName: String?
    var meta: DownloadManager.SeriesMeta?
    var compact = false
    @State private var message: String?

    private func run(_ dest: DownloadDest) {
        guard let url else { return }
        do {
            if let justSet {
                try DownloadManager.shared.downloadJustSet(url: url, kind: justSet, episode: episodeName,
                                                           meta: meta ?? .init(name: title), headers: headers, dest: dest)
            } else {
                try DownloadManager.shared.download(url: url, title: title, subfolder: subfolder, headers: headers)
            }
            message = "Descargando «\(title)» \(dest.sentNotice). Lo puede seguir en Ajustes › Descargas."
        } catch { message = error.localizedDescription }
    }

    var body: some View {
        Group {
            if justSet != nil {
                // Con formato de JustSet se puede elegir: al servidor o a este iPhone.
                DownloadDestMenu(action: run) {
                    if compact { Image(systemName: "arrow.down.circle") } else { Label("Descargar", systemImage: "arrow.down.circle") }
                }
            } else {
                Button { run(.server) } label: {
                    if compact { Image(systemName: "arrow.down.circle") } else { Label("Descargar a su PC", systemImage: "arrow.down.circle") }
                }
            }
        }
        .disabled(url == nil)
        .alert("Descargas", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }
}

/// ZIP sin compresión (las imágenes ya están comprimidas): suficiente para un .cbz.
enum StoreZip {
    private static let table: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ d: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        for b in d { c = table[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFFFFFF
    }

    static func make(_ files: [(String, Data)]) -> Data {
        var out = Data()
        var central = Data()
        func u16(_ v: Int, _ d: inout Data) { var x = UInt16(truncatingIfNeeded: v).littleEndian; d.append(Data(bytes: &x, count: 2)) }
        func u32(_ v: UInt32, _ d: inout Data) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        for (name, data) in files {
            let nameData = Data(name.utf8)
            let crc = crc32(data)
            let offset = UInt32(out.count)
            u32(0x04034b50, &out); u16(20, &out); u16(0x0800, &out); u16(0, &out); u16(0, &out); u16(0x21, &out)
            u32(crc, &out); u32(UInt32(data.count), &out); u32(UInt32(data.count), &out)
            u16(nameData.count, &out); u16(0, &out); out.append(nameData); out.append(data)
            u32(0x02014b50, &central); u16(20, &central); u16(20, &central); u16(0x0800, &central); u16(0, &central)
            u16(0, &central); u16(0x21, &central); u32(crc, &central); u32(UInt32(data.count), &central); u32(UInt32(data.count), &central)
            u16(nameData.count, &central); u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central)
            u32(0, &central); u32(offset, &central); central.append(nameData)
        }
        let cdOffset = UInt32(out.count)
        out.append(central)
        u32(0x06054b50, &out); u16(0, &out); u16(0, &out); u16(files.count, &out); u16(files.count, &out)
        u32(UInt32(central.count), &out); u32(cdOffset, &out); u16(0, &out)
        return out
    }
}
