import SwiftUI

/// Identificador fijo para los vídeos que vienen de extensiones (no pertenecen a ninguna fuente Xtream).
let extensionSourceID = UUID(uuidString: "00000000-0000-0000-0000-0000000E7E71")!

// MARK: - Bloque en los apartados

/// Filas de las fuentes integradas, para H (anime +18 y JAV) y Manga.
struct BuiltinSourcesBlock: View {
    let categories: [ExtensionInfo.Category]
    @State private var hub = ExtensionHub.shared

    var body: some View {
        let list = categories.flatMap { hub.extensions(in: $0) }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 22) {
                ForEach(list) { e in ExtensionRow(ext: e) }
            }
        }
    }
}

private struct ExtensionRow: View {
    let ext: ExtensionInfo
    @State private var items: [ExtItem]?
    @State private var error: String?
    @State private var headers: [String: String] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NavigationLink(value: ExtRoute.source(ext)) {
                HStack(spacing: 10) {
                    RemoteImage(url: ext.iconUrl, placeholderIcon: "puzzlepiece.extension.fill")
                        .frame(width: 24, height: 24)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    Text(ext.name).font(.title3.bold())
                    Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal)

            if let items {
                if items.isEmpty {
                    Text(error.map { "No respondió: \($0)" } ?? "Sin resultados")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: 12) {
                            ForEach(items) { it in
                                NavigationLink(value: ExtRoute.detail(ext, it)) {
                                    ExtCard(item: it, headers: headers, width: 120)
                                }
                                .buttonStyle(PressableStyle(scale: 0.95))
                            }
                        }
                        .padding(.horizontal)
                    }
                    .scrollIndicators(.hidden)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .task {
            guard items == nil else { return }
            headers = await ExtensionHub.shared.headers(for: ext)
            do {
                items = Array(try await ExtensionHub.shared.page(ext, mode: "latest", page: 1).items.prefix(20))
            } catch {
                self.error = error.localizedDescription
                items = []
            }
        }
    }
}

struct ExtCard: View {
    let item: ExtItem
    var headers: [String: String] = [:]
    var width: CGFloat? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HeaderImage(url: item.imageUrl, headers: headers)
                .aspectRatio(2 / 3, contentMode: .fit)
                .frame(width: width)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 5)
            Text(item.name)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .frame(width: width, alignment: .leading)
        }
        .foregroundStyle(.white)
    }
}

/// Imagen remota que puede necesitar cabeceras (Referer).
struct HeaderImage: View {
    let url: URL?
    var headers: [String: String] = [:]
    var fit = false
    var maxWidth: CGFloat? = nil
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
                    .transition(.opacity)
            } else if failed || url == nil {
                LinearGradient(colors: [.white.opacity(0.08), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom)
                    .overlay(Image(systemName: "photo").foregroundStyle(.white.opacity(0.25)))
            } else {
                ShimmerView()
            }
        }
        .clipped()
        .animation(.easeOut(duration: 0.3), value: image != nil)
        .task(id: url) {
            guard let url else { return }
            let img = await ImageLoader.shared.image(for: url, maxWidth: maxWidth, headers: headers)
            image = img
            failed = img == nil
        }
    }
}

// MARK: - Fuente

struct ExtSourceScreen: View {
    let ext: ExtensionInfo
    @State private var mode = "popular"
    @State private var query = ""
    @State private var items: [ExtItem] = []
    @State private var page = 1
    @State private var more = false
    @State private var loading = false
    @State private var error: String?
    @State private var headers: [String: String] = [:]
    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Picker("Orden", selection: $mode) {
                    Text("Populares").tag("popular")
                    Text("Recientes").tag("latest")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                if let error { Text(error).font(.footnote).foregroundStyle(.red).padding(.horizontal) }

                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                        NavigationLink(value: ExtRoute.detail(ext, it)) { ExtCard(item: it, headers: headers) }
                            .buttonStyle(PressableStyle(scale: 0.95))
                            .onAppear { if i == items.count - 1 && more && !loading { Task { await load(reset: false) } } }
                    }
                }
                .padding(.horizontal)

                if loading { ProgressView().padding() }
            }
            .padding(.vertical)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(ext.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Buscar en \(ext.name)")
        .onSubmit(of: .search) { Task { await load(reset: true) } }
        .onChange(of: query) { _, q in if q.isEmpty { Task { await load(reset: true) } } }
        .task(id: mode) { await load(reset: true) }
        .task { headers = await ExtensionHub.shared.headers(for: ext) }
    }

    private func load(reset: Bool) async {
        loading = true
        error = nil
        let next = reset ? 1 : page + 1
        do {
            let m = query.isEmpty ? mode : "search"
            let r = try await ExtensionHub.shared.page(ext, mode: m, query: query, page: next)
            withAnimation(.smooth) { items = reset ? r.items : items + r.items }
            more = r.more && !r.items.isEmpty
            page = next
        } catch {
            if error.isCancellation { loading = false; return }
            self.error = error.localizedDescription
            if reset { items = [] }
        }
        loading = false
    }
}

// MARK: - Ficha

struct ExtDetailScreen: View {
    let ext: ExtensionInfo
    let item: ExtItem
    @Environment(AppModel.self) private var model
    @State private var detail: ExtDetail?
    @State private var error: String?
    @State private var busy: String?
    @State private var choices: (ExtChapter, [ExtVideo])?
    @State private var playing: PlaybackRequest?
    @State private var reading: ExtChapter?
    @State private var headers: [String: String] = [:]
    @State private var notice: String?
    @State private var showFullSynopsis = false
    @State private var names: (romaji: String, english: String?)?
    @State private var aniProgress = 0
    @State private var batch: (done: Int, total: Int)?
    @State private var confirmAll = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ZStack(alignment: .bottomLeading) {
                    // La imagen se recorta a su marco: si no, una portada alta se sale y tapa la sinopsis.
                    Color.clear.frame(height: 320)
                        .overlay(HeaderImage(url: detail?.imageUrl ?? item.imageUrl, headers: headers))
                        .clipped()
                        .overlay(LinearGradient(colors: [.clear, Theme.background.opacity(0.7), Theme.background], startPoint: .center, endPoint: .bottom))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(mainName)
                            .font(.system(size: 26, weight: .heavy, design: .rounded))
                            .lineLimit(3).minimumScaleFactor(0.7)
                            .contextMenu { Button { UIPasteboard.general.string = mainName } label: { Label("Copiar nombre", systemImage: "doc.on.doc") } }
                        ForEach(altNames, id: \.self) { n in
                            Text(n).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                                .contextMenu { Button { UIPasteboard.general.string = n } label: { Label("Copiar nombre", systemImage: "doc.on.doc") } }
                        }
                        if let detail, !detail.genres.isEmpty {
                            Text(detail.genres.prefix(5).joined(separator: " · ")).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .padding()
                }

                if let detail {
                    if !detail.description.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(detail.description).font(.subheadline).foregroundStyle(.white.opacity(0.85))
                                .lineLimit(showFullSynopsis ? nil : 4)
                            Button(showFullSynopsis ? "Menos" : "Más") { withAnimation(.smooth) { showFullSynopsis.toggle() } }
                                .font(.caption.bold()).tint(Theme.accent)
                        }
                        .padding(.horizontal)
                    }
                    if !detail.chapters.isEmpty {
                        HStack(spacing: 10) {
                            Label("\(detail.chapters.count) \(ext.isAnime ? "episodios" : "capítulos")", systemImage: ext.isAnime ? "play.rectangle.on.rectangle" : "books.vertical")
                                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            if let batch { Text("Preparando \(batch.done) de \(batch.total)…").font(.caption).foregroundStyle(.secondary) }
                        }
                        .padding(.horizontal)
                    }
                    LazyVStack(spacing: 8) {
                        ForEach(detail.chapters) { ch in
                            Button { open(ch) } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.08))
                                        if busy == ch.url { ProgressView() } else {
                                            Image(systemName: ext.isAnime ? "play.fill" : "book.fill").font(.footnote.bold())
                                        }
                                    }
                                    .frame(width: 36, height: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ch.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                            .foregroundStyle(isSeen(ch) ? .secondary : .primary)
                                        let sub = [isSeen(ch) ? "Visto" : nil, ch.scanlator].compactMap { $0 }.filter { !$0.isEmpty }
                                        if !sub.isEmpty { Text(sub.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                                    }
                                    Spacer()
                                    if isSeen(ch) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent.opacity(0.8)) }
                                }
                                .padding(10)
                                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(PressableStyle(scale: 0.98))
                            .contextMenu {
                                Button { toggleSeen(ch) } label: { Label(isSeen(ch) ? "Marcar como no visto" : "Marcar como visto", systemImage: isSeen(ch) ? "eye.slash" : "eye") }
                                ForEach(DownloadDest.allCases) { d in
                                    Button { ext.isAnime ? downloadEpisode(ch, to: d) : downloadChapter(ch, to: d) } label: {
                                        Label("Descargar \(d.label.lowercased())", systemImage: d.icon)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                } else if let error {
                    Text(error).foregroundStyle(.red).padding()
                } else {
                    ProgressView("Preguntando a \(ext.name)…").frame(maxWidth: .infinity).padding(.top, 30)
                }
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .background(Theme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if let detail, !detail.chapters.isEmpty, ext.category != .jav || detail.chapters.count > 1 {
                // Descarga personalizada, como en Mangayomi.
                ToolbarItem(placement: .topBarTrailing) {
                    DownloadBatchMenu(unit: unit, units: unit == "episodio" ? "episodios" : "capítulos") { d, b in
                        switch b {
                        case .next(let n): downloadNext(n, to: d)
                        case .unseen: downloadMany(unseen, to: d)
                        case .all: downloadMany(detail.chapters, to: d)
                        }
                    } label: { Image(systemName: "arrow.down.circle") }
                    .disabled(batch != nil)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { confirmAll = true } label: { Image(systemName: "arrow.down.to.line.circle.fill") }
                        .disabled(batch != nil)
                }
            }
            ToolbarItem(placement: .topBarTrailing) { ExtFavoriteButton(ext: ext, item: savedItem) }
            ToolbarItem(placement: .topBarTrailing) { AddToPlaylistButton(entry: .ext(ext, savedItem)) }
            if ext.category != .jav {
                ToolbarItem(placement: .topBarTrailing) { AniListFavButton(title: savedItem.name, type: ext.isAnime ? .anime : .manga) }
            }
        }
        .task {
            headers = await ExtensionHub.shared.headers(for: ext)
            do { detail = try await ExtensionHub.shared.detail(ext, link: item.link) } catch { self.error = error.localizedDescription }
            if ext.category != .jav {
                let type: AniList.MediaType = ext.isAnime ? .anime : .manga
                aniProgress = await AniList.shared.progress(for: sourceTitle, type: type) ?? 0
                if let n = await AniList.shared.standardNames(for: sourceTitle, type: type) { names = n }
            }
        }
        .confirmationDialog("¿Descargar \(detail?.chapters.count ?? 0) \(unit == "episodio" ? "episodios" : "capítulos")?", isPresented: $confirmAll, titleVisibility: .visible) {
            ForEach(DownloadDest.allCases) { d in
                Button("Todo \(d.label.lowercased())") { downloadMany(detail?.chapters ?? [], to: d) }
            }
        } message: { Text("Se descargan por orden, del primero al último.") }
        .confirmationDialog("Elija servidor", isPresented: Binding(get: { choices != nil }, set: { if !$0 { choices = nil } }), titleVisibility: .visible) {
            if let c = choices {
                ForEach(c.1) { v in Button(v.quality) { play(v, c.0) } }
            }
        }
        .fullScreenCover(item: $playing) { PlayerScreen(request: $0) }
        .alert("Descargas", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(notice ?? "") }
        .fullScreenCover(item: $reading) { ch in ExtReaderScreen(ext: ext, chapter: ch, title: detail?.name ?? item.name).environment(model) }
    }

    /// Descarga un capítulo de manga como .cbz para JustSet (JustWatch/Manga/<Fuente>/<Título>/).
    private func downloadChapter(_ ch: ExtChapter, to dest: DownloadDest = .server) {
        Task {
            if let why = await startChapter(ch, to: dest) { notice = why } else { notice = "Descargando «\(ch.name)» \(dest.sentNotice) (Ajustes › Descargas)." }
        }
    }

    /// Descarga el episodio a la carpeta de su PC.
    private func downloadEpisode(_ ch: ExtChapter, to dest: DownloadDest = .server) {
        busy = ch.url
        Task {
            defer { busy = nil }
            if let why = await startEpisode(ch, to: dest) { notice = why } else { notice = "Descargando «\(ch.name)» \(dest.sentNotice) (Ajustes › Descargas)." }
        }
    }

    /// Versiones sin aviso para las descargas por lotes.
    private func downloadEpisodeQuiet(_ ch: ExtChapter, to dest: DownloadDest) async -> Bool { await startEpisode(ch, to: dest) == nil }
    private func downloadChapterQuiet(_ ch: ExtChapter, to dest: DownloadDest) async -> Bool { await startChapter(ch, to: dest) == nil }

    /// Pone el capítulo en la cola de descargas; devuelve el motivo si falla.
    private func startChapter(_ ch: ExtChapter, to dest: DownloadDest = .server) async -> String? {
        let title = sourceTitle
        let e = ext
        let meta = DownloadManager.SeriesMeta(name: title, imageUrl: detail?.imageUrl ?? item.imageUrl,
                                              description: detail?.description ?? "", genres: detail?.genres ?? [],
                                              imageHeaders: headers)
        do {
            try DownloadManager.shared.downloadMangaChapter(source: e.name, adult: e.isNsfw || e.category != .anime,
                                                            title: title, chapter: ch.name, meta: meta, dest: dest) {
                try await ExtensionHub.shared.resolvedPages(e, url: ch.url)
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Prueba los servidores en el orden de la fuente y usa el primero que da vídeo de verdad
    /// (algunos responden texto, como «[]», en vez del archivo). Devuelve el motivo si falla.
    private func startEpisode(_ ch: ExtChapter, to dest: DownloadDest = .server) async -> String? {
        do {
            let list = try await ExtensionHub.shared.videos(ext, url: ch.url)
            guard !list.isEmpty else { return "Ese episodio no tiene vídeos para descargar." }
            var chosen: (ExtVideo, URL)?
            var failures: [String] = []
            for v in list {
                guard let u = URL(string: v.url), u.scheme?.hasPrefix("http") == true else { continue }
                if let why = await HLSDownloader.probe(u, headers: v.headers) {
                    failures.append("\(v.quality): \(why)")
                    continue
                }
                chosen = (v, u)
                break
            }
            guard let pick = chosen else {
                return "Ningún servidor dio el vídeo. " + failures.prefix(3).joined(separator: " · ")
            }
            let (v, url) = pick
            let title = sourceTitle
            // Formato de JustSet: JustWatch/Anime/<Fuente>/<Serie>/Episodio N.mp4 o JustWatch/JAV/<T>/<T>.mp4,
            // con cover.jpg y metadata.json.
            let meta = DownloadManager.SeriesMeta(name: title, imageUrl: detail?.imageUrl ?? item.imageUrl,
                                                  description: detail?.description ?? "", genres: detail?.genres ?? [],
                                                  imageHeaders: headers)
            let kind: DownloadManager.JustSet = ext.category == .jav
                ? .jav(title: title)
                : .anime(series: title, adult: ext.category == .hentai || ext.isNsfw, season: nil)
            try DownloadManager.shared.downloadJustSet(url: url, kind: kind, episode: ch.name, meta: meta, headers: v.headers,
                                                       dest: dest, source: ext.name)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var sourceTitle: String { detail?.name.isEmpty == false ? detail!.name : item.name }
    private var unit: String { ext.isAnime ? "episodio" : "capítulo" }
    /// Inglés arriba (si AniList lo tiene); si no, romaji.
    private var mainName: String {
        if let e = names?.english, !e.isEmpty { return e }
        return names?.romaji ?? sourceTitle
    }
    private var altNames: [String] {
        let main = mainName.lowercased()
        var out: [String] = []
        for n in [names?.romaji, sourceTitle].compactMap({ $0 }) where n.lowercased() != main && !out.contains(n) { out.append(n) }
        return out
    }

    private func key(_ ch: ExtChapter) -> String { "ext:\(ext.id):\(ch.url)" }

    /// Visto aquí (85 % o leído hasta el final), o con número dentro del progreso de AniList.
    private func isSeen(_ ch: ExtChapter) -> Bool {
        if model.watchedKeys.contains(key(ch)) { return true }
        if aniProgress > 0, let n = AniList.number(in: ch.name) { return n <= aniProgress }
        return false
    }

    private func toggleSeen(_ ch: ExtChapter) {
        if model.watchedKeys.contains(key(ch)) { model.watchedKeys.remove(key(ch)) } else { model.watchedKeys.insert(key(ch)) }
    }

    /// Del más viejo al más nuevo (las fuentes suelen listar al revés).
    private var oldestFirst: [ExtChapter] {
        guard let chapters = detail?.chapters else { return [] }
        let nums = chapters.compactMap { AniList.number(in: $0.name) }
        if nums.count == chapters.count { return chapters.sorted { (AniList.number(in: $0.name) ?? 0) < (AniList.number(in: $1.name) ?? 0) } }
        return chapters.reversed()
    }

    private var unseen: [ExtChapter] { oldestFirst.filter { !isSeen($0) } }

    /// Los siguientes N después del último visto.
    private func downloadNext(_ n: Int, to dest: DownloadDest = .server) {
        let list = oldestFirst
        let start = (list.lastIndex(where: isSeen).map { $0 + 1 }) ?? 0
        downloadMany(Array(list.dropFirst(start).prefix(n)), to: dest)
    }

    /// Descarga varios, de uno en uno y del más viejo al más nuevo.
    private func downloadMany(_ list: [ExtChapter], to dest: DownloadDest = .server) {
        let wanted = Set(list.map(\.url))
        let order = oldestFirst.filter { wanted.contains($0.url) }
        guard !order.isEmpty, batch == nil else {
            if order.isEmpty { notice = "No hay \(unit == "episodio" ? "episodios" : "capítulos") que descargar." }
            return
        }
        batch = (0, order.count)
        Task {
            var failed = 0
            for (i, ch) in order.enumerated() {
                if ext.isAnime { if await !downloadEpisodeQuiet(ch, to: dest) { failed += 1 } } else { if await !downloadChapterQuiet(ch, to: dest) { failed += 1 } }
                batch = (i + 1, order.count)
            }
            batch = nil
            notice = failed == 0
                ? "Mandados \(order.count) \(dest.sentNotice) (Ajustes › Descargas)."
                : "Mandados \(order.count - failed) de \(order.count). \(failed) no tenían un servidor que funcionara."
        }
    }

    /// El elemento con nombre y portada definitivos (los del detalle si ya cargó).
    private var savedItem: ExtItem {
        ExtItem(name: detail?.name.isEmpty == false ? detail!.name : item.name,
                imageUrl: item.imageUrl ?? detail?.imageUrl, link: item.link)
    }

    private func open(_ ch: ExtChapter) {
        guard ext.isAnime else { reading = ch; return }
        busy = ch.url
        Task {
            defer { busy = nil }
            do {
                let list = try await ExtensionHub.shared.videos(ext, url: ch.url)
                if list.isEmpty { error = "La extensión no encontró vídeos para \(ch.name)."; return }
                if list.count == 1 { play(list[0], ch) } else { choices = (ch, list) }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func play(_ v: ExtVideo, _ ch: ExtChapter) {
        playing = Self.request(ext: ext, link: item.link, title: detail?.name ?? item.name, poster: detail?.imageUrl ?? item.imageUrl,
                               chapters: detail?.chapters ?? [], chapter: ch, video: v)
    }

    /// Petición de un episodio de extensión. Su `next` resuelve el vídeo del episodio siguiente cuando haga falta,
    /// con la misma calidad/servidor si la hay.
    private static func request(ext: ExtensionInfo, link: String, title: String, poster: URL?, chapters: [ExtChapter],
                                chapter ch: ExtChapter, video v: ExtVideo) -> PlaybackRequest? {
        guard let url = URL(string: v.url) else { return nil }
        let media = MediaItem(id: "ext:\(ext.id):\(link)", sourceID: extensionSourceID, remoteID: link, kind: .episode,
                              title: title, posterURL: poster, streamURL: url)
        let idx = chapters.firstIndex(of: ch) ?? 0
        let epNumber = AniList.number(in: ch.name) ?? (chapters.count - idx)
        let anime = ext.category == .jav ? nil : AnimeRef(series: title, episode: epNumber)
        var r = PlaybackRequest(key: "ext:\(ext.id):\(ch.url)", url: url, title: title, subtitle: "\(ch.name) · \(v.quality)",
                                item: media, headers: v.headers, anime: anime)
        if let following = nextChapter(after: ch, in: chapters) {
            r.next = NextUp(label: following.name) {
                let list = try await ExtensionHub.shared.videos(ext, url: following.url)
                guard let video = list.first(where: { $0.quality == v.quality }) ?? list.first else { return nil }
                return request(ext: ext, link: link, title: title, poster: poster, chapters: chapters, chapter: following, video: video)
            }
        }
        return r
    }

    /// El episodio con el número siguiente; si los nombres no traen número, el de al lado
    /// (las listas de Mangayomi suelen ir del más nuevo al más viejo).
    private static func nextChapter(after ch: ExtChapter, in chapters: [ExtChapter]) -> ExtChapter? {
        if let n = AniList.number(in: ch.name) {
            return chapters.first { AniList.number(in: $0.name) == n + 1 }
        }
        guard let i = chapters.firstIndex(of: ch), i > 0 else { return nil }
        return chapters[i - 1]
    }
}

// MARK: - Lector

/// Página del lector. Si la fuente solo dio la página HTML (lazy), pide su imagen al aparecer:
/// así al abrir un capítulo no se descarga todo de golpe.
struct ExtPageImage: View {
    let ext: ExtensionInfo
    let page: ExtPage
    @State private var resolved: ExtPage?
    @State private var failed = false

    var body: some View {
        Group {
            if let resolved {
                HeaderImage(url: resolved.url, headers: resolved.headers, fit: true, maxWidth: 1400)
            } else if failed {
                HeaderImage(url: nil, fit: true)
            } else {
                ShimmerView()
            }
        }
        .task(id: page.url) {
            guard resolved == nil else { return }
            do { resolved = try await ExtensionHub.shared.image(ext, for: page) } catch { failed = true }
        }
    }
}

struct ExtReaderScreen: View {
    let ext: ExtensionInfo
    let chapter: ExtChapter
    let title: String
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var pages: [ExtPage]?
    @State private var error: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            ScrollView {
                LazyVStack(spacing: 2) {
                    if let pages {
                        ForEach(Array(pages.enumerated()), id: \.offset) { i, p in
                            ExtPageImage(ext: ext, page: p)
                                .frame(maxWidth: .infinity, minHeight: 200)
                                .onAppear {
                                    // Al llegar al final del capítulo se marca en AniList.
                                    if i + 1 >= max(1, Int(Double(pages.count) * 0.9)) {
                                        if let n = AniList.number(in: chapter.name) { AniList.shared.track(title: title, number: n, type: .manga) }
                                        let key = "ext:\(ext.id):\(chapter.url)"
                                        if !model.watchedKeys.contains(key) { model.watchedKeys.insert(key) }
                                    }
                                }
                        }
                    } else if let error {
                        Text(error).foregroundStyle(.red).padding(.top, 120)
                    } else {
                        ProgressView().padding(.top, 200)
                    }
                }
            }
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.headline).padding(12).background(.ultraThinMaterial, in: Circle())
                }
                VStack(alignment: .leading) {
                    Text(title).font(.subheadline.bold()).lineLimit(1)
                    Text(pages.map { "\(chapter.name) · \($0.count) páginas" } ?? chapter.name).font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            }
            .padding()
        }
        .foregroundStyle(.white)
        .task {
            do { pages = try await ExtensionHub.shared.pages(ext, url: chapter.url) } catch { self.error = error.localizedDescription }
        }
    }
}
