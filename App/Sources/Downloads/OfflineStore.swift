import SwiftUI
import AVKit

/// Destino de una descarga: la carpeta Importar del servidor (Samba) o este dispositivo, para verlo sin internet en la app.
enum DownloadDest: String, CaseIterable, Identifiable {
    case server, device
    var id: String { rawValue }
    var label: String { self == .server ? "Al servidor (su PC)" : "A este iPhone" }
    var icon: String { self == .server ? "externaldrive.connected.to.line.below" : "iphone.and.arrow.forward" }
    var sentNotice: String { self == .server ? "a su PC" : "a este iPhone" }
}

/// Lo descargado en el propio iPhone: Application Support/Offline/<serie>/…, con un índice en index.json.
/// Manga = una carpeta de imágenes por capítulo; vídeo = un archivo por episodio.
@MainActor
@Observable
final class OfflineStore {
    static let shared = OfflineStore()

    struct Item: Codable, Identifiable, Hashable {
        var id: String { path }
        var name: String
        /// Relativo a la carpeta de la serie: carpeta del capítulo o archivo del vídeo.
        var path: String
        var isVideo: Bool
        var pages: Int = 0
        var bytes: Int64 = 0
        var date = Date()
        /// Ya visto o leído entero (en el reproductor o el lector de aquí).
        var seen: Bool?
    }

    struct Series: Codable, Identifiable, Hashable {
        var id: String { key }
        var key: String
        var title: String
        var source: String
        var isManga: Bool
        var adult: Bool
        var hasCover = false
        var items: [Item] = []
        var bytes: Int64 { items.reduce(0) { $0 + $1.bytes } }
    }

    /// Qué hay que guardar y dónde (lo lleva cada trabajo de descarga).
    struct Target: Sendable {
        var title: String
        var source: String
        var isManga: Bool
        var adult: Bool
        var itemName: String
        var cover: URL?
        var coverHeaders: [String: String] = [:]
        var key: String { DownloadManager.safeName("\(source) - \(title)") }
    }

    private(set) var series: [Series] = []
    /// Borrar cada episodio o capítulo al terminar de verlo o leerlo aquí.
    var autoDeleteSeen: Bool = UserDefaults.standard.bool(forKey: "offline.autoDeleteSeen") {
        didSet { UserDefaults.standard.set(autoDeleteSeen, forKey: "offline.autoDeleteSeen") }
    }

    nonisolated static var root: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("Offline", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? dir.setResourceValues(values)
        }
        return dir
    }
    private var indexURL: URL { Self.root.appendingPathComponent("index.json") }

    private init() {
        if let data = try? Data(contentsOf: indexURL), let list = try? JSONDecoder().decode([Series].self, from: data) {
            series = list
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(series) { try? data.write(to: indexURL, options: .atomic) }
    }

    nonisolated static func folder(for key: String) -> URL { root.appendingPathComponent(key, isDirectory: true) }
    func folder(_ s: Series) -> URL { Self.folder(for: s.key) }
    func url(_ item: Item, in s: Series) -> URL { folder(s).appendingPathComponent(item.path) }
    func cover(_ s: Series) -> URL? { s.hasCover ? folder(s).appendingPathComponent("cover.jpg") : nil }

    /// Páginas de un capítulo guardado, en orden.
    func pages(_ item: Item, in s: Series) -> [URL] {
        let dir = url(item, in: s)
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func has(_ t: Target) -> Bool {
        series.first { $0.key == t.key }?.items.contains { $0.name == t.itemName } ?? false
    }

    /// Registra lo descargado (y baja la portada la primera vez).
    func add(_ t: Target, path: String, isVideo: Bool, pages: Int, bytes: Int64) {
        let item = Item(name: t.itemName, path: path, isVideo: isVideo, pages: pages, bytes: bytes)
        if let i = series.firstIndex(where: { $0.key == t.key }) {
            series[i].items.removeAll { $0.name == t.itemName }
            series[i].items.append(item)
            series[i].items.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        } else {
            series.insert(Series(key: t.key, title: t.title, source: t.source, isManga: t.isManga, adult: t.adult, items: [item]), at: 0)
        }
        save()
        if let i = series.firstIndex(where: { $0.key == t.key }), !series[i].hasCover, let c = t.cover {
            let dest = Self.folder(for: t.key).appendingPathComponent("cover.jpg")
            let key = t.key
            var req = URLRequest(url: c)
            t.coverHeaders.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
            Task {
                if let (data, resp) = try? await URLSession.shared.data(for: req),
                   (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 0), data.count > 500,
                   (try? data.write(to: dest)) != nil,
                   let j = self.series.firstIndex(where: { $0.key == key }) {
                    self.series[j].hasCover = true
                    self.save()
                }
            }
        }
    }

    func remove(_ item: Item, from s: Series) {
        try? FileManager.default.removeItem(at: url(item, in: s))
        guard let i = series.firstIndex(where: { $0.key == s.key }) else { return }
        series[i].items.removeAll { $0.path == item.path }
        if series[i].items.isEmpty { remove(series[i]) } else { save() }
    }

    func remove(_ s: Series) {
        try? FileManager.default.removeItem(at: folder(s))
        series.removeAll { $0.key == s.key }
        save()
    }

    var totalBytes: Int64 { series.reduce(0) { $0 + $1.bytes } }
    var seenBytes: Int64 { series.reduce(0) { $0 + $1.items.filter { $0.seen == true }.reduce(0) { $0 + $1.bytes } } }

    /// Marca como visto o leído; con «Borrar al terminar», lo borra.
    func finished(_ item: Item, in key: String) {
        guard let i = series.firstIndex(where: { $0.key == key }),
              let j = series[i].items.firstIndex(where: { $0.path == item.path }) else { return }
        if autoDeleteSeen { remove(series[i].items[j], from: series[i]); return }
        guard series[i].items[j].seen != true else { return }
        series[i].items[j].seen = true
        save()
    }

    /// Borra todo lo ya visto o leído.
    func removeSeen() {
        for s in series { for item in s.items where item.seen == true { if let cur = series.first(where: { $0.key == s.key }) { remove(item, from: cur) } } }
    }

    nonisolated static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue { return (try? fm.attributesOfItem(atPath: url.path)[.size] as? Int64) ?? 0 }
        let files = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

// MARK: - Pantallas

/// «Descargados»: lo guardado en el iPhone, para leer o ver sin internet.
struct OfflineLibraryScreen: View {
    @Environment(AppModel.self) private var model
    @Bindable private var store = OfflineStore.shared

    private var visible: [OfflineStore.Series] {
        store.series.filter { !$0.adult || (model.showAdult && !(model.lockAdult && !model.adultUnlocked)) }
    }

    var body: some View {
        List {
            if visible.isEmpty {
                EmptyStateView(icon: "arrow.down.circle", title: "Aún no hay nada descargado",
                               message: "En una ficha, use descargar › «A este iPhone» para leer o ver sin internet.")
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(visible) { s in
                        NavigationLink { OfflineSeriesScreen(key: s.key) } label: {
                            HStack(spacing: 12) {
                                OfflineCover(url: store.cover(s))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(s.title).font(.subheadline.bold()).lineLimit(2)
                                    Text("\(s.source) · \(s.items.count) \(s.isManga ? "capítulos" : "episodios")")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text(ByteCountFormatter.string(fromByteCount: s.bytes, countStyle: .file))
                                        .font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions { Button(role: .destructive) { store.remove(s) } label: { Label("Borrar", systemImage: "trash") } }
                    }
                } footer: {
                    Text("Ocupa \(ByteCountFormatter.string(fromByteCount: store.totalBytes, countStyle: .file)) en este iPhone.")
                }
                Section {
                    Toggle("Borrar al terminar de ver o leer", isOn: $store.autoDeleteSeen)
                    if store.seenBytes > 0 {
                        Button(role: .destructive) { withAnimation { store.removeSeen() } } label: {
                            Label("Borrar lo ya visto o leído (\(ByteCountFormatter.string(fromByteCount: store.seenBytes, countStyle: .file)))", systemImage: "trash")
                        }
                    }
                } footer: {
                    Text("Cuenta como terminado un episodio visto al 90 % o un capítulo leído hasta la última página, aquí en Descargados.")
                }
            }
        }
        .navigationTitle("Descargados")
    }
}

private struct OfflineCover: View {
    let url: URL?
    var body: some View {
        Group {
            if let url, let img = UIImage(contentsOfFile: url.path) {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                Theme.surface.overlay(Image(systemName: "photo").foregroundStyle(.secondary))
            }
        }
        .frame(width: 54, height: 76)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct OfflineSeriesScreen: View {
    let key: String
    @State private var store = OfflineStore.shared
    @State private var reading: OfflineStore.Item?
    @State private var playing: OfflineStore.Item?

    private var series: OfflineStore.Series? { store.series.first { $0.key == key } }

    var body: some View {
        List {
            if let s = series {
                ForEach(s.items) { item in
                    Button {
                        if item.isVideo { playing = item } else { reading = item }
                    } label: {
                        HStack {
                            Image(systemName: item.seen == true ? "checkmark.circle.fill" : item.isVideo ? "play.circle.fill" : "book.fill")
                                .foregroundStyle(item.seen == true ? Color.secondary : Theme.accent)
                            VStack(alignment: .leading) {
                                Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                Text(item.isVideo ? ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file)
                                                  : "\(item.pages) páginas · \(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions { Button(role: .destructive) { store.remove(item, from: s) } label: { Label("Borrar", systemImage: "trash") } }
                }
            }
        }
        .navigationTitle(series?.title ?? "")
        .fullScreenCover(item: $reading) { item in
            if let s = series {
                OfflineReader(title: s.title, chapter: item.name, pages: store.pages(item, in: s)) { store.finished(item, in: key) }
            }
        }
        .fullScreenCover(item: $playing) { item in
            if let s = series { OfflinePlayer(url: store.url(item, in: s)) { store.finished(item, in: key) } }
        }
    }
}

/// Lector de un capítulo guardado: tira vertical de imágenes locales.
struct OfflineReader: View {
    let title: String
    let chapter: String
    let pages: [URL]
    var onFinish: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var done = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(pages, id: \.self) { OfflinePage(url: $0) }
                    // Llegar al final cuenta como leído (se apunta al cerrar).
                    Color.clear.frame(height: 1).onAppear { if !pages.isEmpty { done = true } }
                }
            }
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).padding(12).background(.ultraThinMaterial, in: Circle())
                }
                VStack(alignment: .leading) {
                    Text(title).font(.subheadline.bold()).lineLimit(1)
                    Text("\(chapter) · \(pages.count) páginas · sin internet").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .padding()
        }
        .preferredColorScheme(.dark)
        .onDisappear { if done { onFinish() } }
    }
}

private struct OfflinePage: View {
    let url: URL
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFit() } else { Color.black.frame(height: 500) }
        }
        .frame(maxWidth: .infinity)
        .task(id: url) {
            let u = url
            image = await Task.detached(priority: .userInitiated) { Self.downsample(u, maxWidth: 1600) }.value
        }
    }

    nonisolated static func downsample(_ url: URL, maxWidth: CGFloat) -> UIImage? {
        let opts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithURL(url as CFURL, opts) else { return nil }
        let thumb: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                      kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: maxWidth * 2]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumb as CFDictionary) else { return UIImage(contentsOfFile: url.path) }
        return UIImage(cgImage: cg)
    }
}

/// Reproductor de un vídeo guardado en el iPhone.
struct OfflinePlayer: View {
    let url: URL
    var onFinish: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var done = false
    @State private var observer: Any?
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let player { VideoPlayer(player: player).ignoresSafeArea() }
            Button { player?.pause(); dismiss() } label: {
                Image(systemName: "xmark").font(.headline).padding(12).background(.ultraThinMaterial, in: Circle())
            }
            .padding()
        }
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            let p = AVPlayer(url: url); player = p; p.play()
            observer = p.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 1), queue: .main) { t in
                let d = p.currentItem?.duration.seconds ?? 0
                if d.isFinite, d > 0, t.seconds / d >= 0.9 { MainActor.assumeIsolated { done = true } }
            }
        }
        .onDisappear {
            player?.pause()
            if let observer { player?.removeTimeObserver(observer) }
            if done { onFinish() }
        }
    }
}

/// Menú de destino para una descarga: «Al servidor» o «A este iPhone».
struct DownloadDestMenu<Label: View>: View {
    var action: (DownloadDest) -> Void
    @ViewBuilder var label: () -> Label
    var body: some View {
        Menu {
            Section("¿Dónde lo guardo?") {
                ForEach(DownloadDest.allCases) { d in
                    Button { action(d) } label: { SwiftUI.Label(d.label, systemImage: d.icon) }
                }
            }
        } label: { label() }
    }
}

/// Cuántos bajar de una vez (como en Mangayomi).
enum DownloadBatch: Hashable {
    case next(Int), unseen, all
}

/// Menú de descarga por lotes con el destino a la vista: una sección por destino.
struct DownloadBatchMenu<L: View>: View {
    var unit: String
    var units: String
    var action: (DownloadDest, DownloadBatch) -> Void
    @ViewBuilder var label: () -> L

    var body: some View {
        Menu {
            ForEach(DownloadDest.allCases) { d in
                Section(d.label) {
                    Button { action(d, .next(1)) } label: { Label("Siguiente \(unit)", systemImage: d.icon) }
                    Button { action(d, .next(5)) } label: { Label("Siguientes 5", systemImage: d.icon) }
                    Button { action(d, .next(10)) } label: { Label("Siguientes 10", systemImage: d.icon) }
                    Button { action(d, .unseen) } label: { Label("Sin \(unit == "episodio" ? "ver" : "leer")", systemImage: d.icon) }
                    Button { action(d, .all) } label: { Label("Todos los \(units)", systemImage: d.icon) }
                }
            }
        } label: { label() }
    }
}
