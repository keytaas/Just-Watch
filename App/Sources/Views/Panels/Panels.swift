import SwiftUI

// MARK: - Explorar (selector tipo App Store)

/// Lo que se elige arriba en Explorar.
enum ExploreKind: String, CaseIterable, Identifiable {
    case video, anime, manga, music, jav, hentai
    var id: String { rawValue }
    var title: String {
        switch self {
        case .video: "Películas y TV"
        case .anime: "Anime"
        case .manga: "Manga"
        case .music: "Música"
        case .jav: "JAV"
        case .hentai: "H"
        }
    }
    var icon: String {
        switch self {
        case .video: "film.stack.fill"
        case .anime: "sparkles"
        case .manga: "book.fill"
        case .music: "music.note"
        case .jav: AppSection.jav.icon
        case .hentai: AppSection.hentai.icon
        }
    }
    var colors: [Color] {
        switch self {
        case .video: AppSection.movies.colors
        case .anime: AppSection.anime.colors
        case .manga: AppSection.manga.colors
        case .music: [Color(red: 1.0, green: 0.35, blue: 0.45), Color(red: 0.75, green: 0.2, blue: 0.9)]
        case .jav: AppSection.jav.colors
        case .hentai: AppSection.hentai.colors
        }
    }
    var isAdult: Bool { self == .jav || self == .hentai }
}

struct ExploreHub: View {
    @Environment(AppModel.self) private var model
    @SceneStorage("exploreKind") private var kind: ExploreKind = .video
    @Namespace private var ns

    private var kinds: [ExploreKind] { ExploreKind.allCases.filter { !$0.isAdult || model.showAdult } }
    private var current: ExploreKind { kinds.contains(kind) ? kind : .video }

    var body: some View {
        NavigationStack {
            Group {
                switch current {
                case .video: TypeBrowser(title: "Películas y TV", sections: [.movies, .series, .live, .other], extCategories: [], colors: current.colors)
                case .anime: TypeBrowser(title: "Anime", sections: [.anime], extCategories: [.anime], colors: current.colors)
                case .jav: TypeBrowser(title: "JAV", sections: [.jav], extCategories: [.jav], colors: current.colors)
                case .hentai: TypeBrowser(title: "H", sections: [.hentai], extCategories: [.hentai], colors: current.colors)
                case .manga: TypeBrowser(title: "Manga", sections: [], extCategories: [.manga], colors: current.colors, manga: true)
                case .music: MusicContent()
                }
            }
            .id(current)
            .transition(.opacity)
            .safeAreaInset(edge: .top, spacing: 0) { topChips }
            .animation(.smooth, value: current)
            .navigationTitle(current == .music ? "Música" : current.title)
            .navigationBarTitleDisplayMode(.inline)
            .appDestinations()
        }
    }

    private var topChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(kinds) { k in
                    let on = k == current
                    Button { withAnimation(.snappySpring) { kind = k } } label: {
                        Label(k.title, systemImage: k.isAdult && model.lockAdult && !model.adultUnlocked ? "lock.fill" : k.icon)
                            .labelStyle(CompactLabel())
                            .font(.footnote.weight(.bold))
                            .lineLimit(1)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .foregroundStyle(on ? .white : .white.opacity(0.75))
                            .background {
                                if on {
                                    Capsule().fill(LinearGradient(colors: k.colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                                        .matchedGeometryEffect(id: "top", in: ns)
                                        .shadow(color: k.colors[0].opacity(0.45), radius: 10, y: 4)
                                } else {
                                    Capsule().fill(Theme.surface)
                                }
                            }
                    }
                    .buttonStyle(PressableStyle(scale: 0.94))
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 6)
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .background(.bar)
        .sensoryFeedback(.selection, trigger: current)
    }
}

/// Icono pequeño pegado al texto (para los chips).
struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.font(.caption.weight(.bold))
            configuration.title
        }
    }
}

// MARK: - Contenido de un tipo (segunda barra con categorías)

/// Qué chip de la segunda barra está elegido.
enum PanelChip: Hashable {
    case all
    case ext(Int)
    case cat(String)
    case manga(MangaList)
}

/// Contenido de un tipo de Explorar: debajo del selector de tipo, una segunda barra con
/// "Todo", las fuentes integradas y las categorías de sus servidores. Cada tipo tiene su buscador.
struct TypeBrowser: View {
    let title: String
    let sections: [AppSection]
    let extCategories: [ExtensionInfo.Category]
    let colors: [Color]
    var manga = false

    @Environment(AppModel.self) private var model
    @State private var chip: PanelChip = .all
    @State private var query = ""
    @Namespace private var ns

    private var adult: Bool { sections.contains(where: \.isAdult) }
    private var locked: Bool { adult && model.lockAdult && !model.adultUnlocked }
    private var exts: [ExtensionInfo] {
        extCategories.filter { $0 == .anime || model.adultAccessible }.flatMap { ExtensionHub.shared.extensions(in: $0) }
    }
    private var cats: [MediaCategory] { sections.flatMap { model.categories(in: $0) } }
    private var mangaLists: [MangaList] {
        guard manga else { return [] }
        return MangaList.allCases.filter { $0 != .adult || model.adultAccessible }
    }
    private var current: PanelChip {
        switch chip {
        case .all: return .all
        case .ext(let id): return exts.contains { $0.id == id } ? chip : .all
        case .cat(let id): return cats.contains { $0.id == id } ? chip : .all
        case .manga(let l): return mangaLists.contains(l) ? chip : .all
        }
    }

    var body: some View {
        Group {
            if locked {
                ScrollView { LockedView { Task { await model.unlockAdult() } }.padding(.top, 40) }
            } else if query.trimmingCharacters(in: .whitespaces).count >= 2 {
                PanelSearchResults(query: query, sections: sections, extCategories: extCategories, includeManga: manga, includeMusic: false)
            } else {
                content
                    .id(current)
                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .safeAreaInset(edge: .top, spacing: 0) {
            if !locked && query.isEmpty && (exts.count + cats.count + mangaLists.count) > 0 { chips }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Buscar en \(title)")
        .animation(.smooth, value: current)
        .animation(.smooth, value: locked)
    }

    @ViewBuilder
    private var content: some View {
        switch current {
        case .all: overview
        case .ext(let id):
            if let e = exts.first(where: { $0.id == id }) { ExtGridView(ext: e) }
        case .cat(let id):
            if let c = cats.first(where: { $0.id == id }) { CategoryGridView(category: c, colors: colors) }
        case .manga(let l): MangaListScreen(list: l)
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if manga { MangaHomeView(showsSearch: false) }
                if !exts.isEmpty { BuiltinSourcesBlock(categories: extCategories.filter { $0 == .anime || model.adultAccessible }) }
                if !cats.isEmpty {
                    Text(exts.isEmpty && !manga ? "Categorías" : "De sus servidores").font(.title3.bold()).padding(.horizontal)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(cats) { c in
                            Button { withAnimation(.snappySpring) { chip = .cat(c.id) } } label: { tile(c) }
                                .buttonStyle(PressableStyle(scale: 0.95))
                        }
                    }
                    .padding(.horizontal)
                }
                if !manga && exts.isEmpty && cats.isEmpty {
                    EmptyStateView(icon: "tray", title: "Aún no hay nada aquí",
                                   message: "Ninguna categoría de sus fuentes cayó en \(title). Puede moverlas en Ajustes → Organizar categorías.",
                                   colors: colors)
                        .padding(.top, 40)
                }
            }
            .padding(.vertical)
            .padding(.bottom, 30)
        }
    }

    private func tile(_ c: MediaCategory) -> some View {
        let sec = model.section(of: c)
        return ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: sec.colors, startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.85)
            Image(systemName: sec.icon)
                .font(.system(size: 54, weight: .bold))
                .foregroundStyle(.white.opacity(0.15))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .offset(x: 10, y: -6)
            Text(c.name)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(12)
        }
        .frame(height: 78)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var chips: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chipButton(.all, "Todo", icon: "square.grid.2x2.fill")
                    ForEach(mangaLists) { l in chipButton(.manga(l), l.title, icon: l.icon) }
                    ForEach(exts) { e in chipButton(.ext(e.id), e.name, icon: "puzzlepiece.extension.fill") }
                    if !exts.isEmpty && !cats.isEmpty {
                        Divider().frame(height: 18).overlay(.white.opacity(0.25))
                    }
                    ForEach(cats) { c in
                        chipButton(.cat(c.id), c.name, icon: sections.count > 1 ? model.section(of: c).icon : nil)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 6)
            }
            .onChange(of: current) { _, v in withAnimation { proxy.scrollTo(v, anchor: .center) } }
        }
        .dynamicTypeSize(...DynamicTypeSize.large)
        .background(.bar)
        .sensoryFeedback(.selection, trigger: current)
    }

    private func chipButton(_ c: PanelChip, _ name: String, icon: String?) -> some View {
        let on = c == current
        return Button { withAnimation(.snappySpring) { chip = c } } label: {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.caption2.weight(.bold)) }
                Text(name).lineLimit(1)
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .foregroundStyle(on ? .white : .white.opacity(0.7))
            .background {
                if on {
                    Capsule().fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing).opacity(0.9))
                        .matchedGeometryEffect(id: "chip", in: ns)
                } else {
                    Capsule().strokeBorder(.white.opacity(0.15))
                }
            }
        }
        .buttonStyle(.plain)
        .id(c)
    }
}

/// Rejilla de una categoría de sus servidores.
struct CategoryGridView: View {
    let category: MediaCategory
    let colors: [Color]
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []
    @State private var loading = true

    var body: some View {
        ScrollView {
            if loading && items.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
            } else if items.isEmpty {
                EmptyStateView(icon: "tray", title: "Vacío", message: "Esta categoría no tiene contenido.", colors: colors)
                    .padding(.top, 40)
            } else {
                ItemGrid(items: items).padding(.vertical)
            }
        }
        .task(id: category.id) {
            loading = true
            let r = (try? await model.items(in: category)) ?? []
            withAnimation(.smooth) { items = r }
            loading = false
        }
    }
}

/// Rejilla de una fuente integrada (populares / recientes, con scroll infinito).
struct ExtGridView: View {
    let ext: ExtensionInfo
    @State private var mode = "popular"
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
        .task(id: mode) { await load(reset: true) }
        .task { headers = await ExtensionHub.shared.headers(for: ext) }
    }

    private func load(reset: Bool) async {
        loading = true
        error = nil
        let next = reset ? 1 : page + 1
        do {
            let r = try await ExtensionHub.shared.page(ext, mode: mode, page: next)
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

// MARK: - Resultados de búsqueda

/// Busca en sus fuentes, en las fuentes integradas, en MangaDex y en YouTube Music según el panel.
struct PanelSearchResults: View {
    let query: String
    let sections: [AppSection]
    let extCategories: [ExtensionInfo.Category]
    let includeManga: Bool
    let includeMusic: Bool
    /// Si es el buscador global, también entran los títulos sin apartado conocido.
    var global = false

    @Environment(AppModel.self) private var model
    @State private var media: [MediaItem] = []
    @State private var ext: [(ExtensionInfo, [ExtItem])] = []
    @State private var manga: [MangaSummary] = []
    @State private var songs: [OnlineSong] = []
    @State private var searching = false
    @State private var extHeaders: [Int: [String: String]] = [:]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if searching && media.isEmpty && ext.isEmpty && manga.isEmpty && songs.isEmpty {
                    ProgressView("Buscando…").frame(maxWidth: .infinity).padding(.top, 60)
                } else if !searching && media.isEmpty && ext.isEmpty && manga.isEmpty && songs.isEmpty {
                    EmptyStateView(icon: "questionmark.circle", title: "Sin resultados", message: "No encontré nada para “\(query)”.")
                        .padding(.top, 60)
                }
                if !media.isEmpty {
                    header("De sus servidores", count: media.count)
                    ItemGrid(items: Array(media.prefix(120)))
                }
                ForEach(ext, id: \.0.id) { e, items in
                    VStack(alignment: .leading, spacing: 10) {
                        header(e.name, count: items.count)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(items) { it in
                                    NavigationLink(value: ExtRoute.detail(e, it)) { ExtCard(item: it, headers: extHeaders[e.id] ?? [:], width: 118) }
                                        .buttonStyle(PressableStyle())
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }
                if !manga.isEmpty {
                    header("Manga (MangaDex)", count: manga.count)
                    MangaGrid(items: manga)
                }
                if !songs.isEmpty {
                    header("Música", count: songs.count)
                    VStack(spacing: 10) {
                        ForEach(songs.prefix(12)) { OnlineSongRow(song: $0) }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.vertical)
        }
        .background(Theme.background.ignoresSafeArea())
        .scrollDismissesKeyboard(.immediately)
        .animation(.smooth, value: media.count + ext.count + manga.count + songs.count)
        .task(id: query) { await run() }
    }

    private func header(_ t: String, count: Int) -> some View {
        HStack {
            Text(t).font(.title3.bold())
            Text("\(count)").font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 2).background(Theme.surfaceStrong, in: Capsule())
        }
        .padding(.horizontal)
    }

    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return }
        try? await Task.sleep(for: .milliseconds(350))
        guard !Task.isCancelled else { return }
        searching = true
        media = []; ext = []; manga = []; songs = []
        await withTaskGroup(of: Void.self) { group in
            if !sections.isEmpty || global {
                group.addTask { @MainActor in
                    let all = await model.search(q)
                    media = all.filter { item in
                        guard let s = model.section(of: item) else { return global || !sections.contains(.anime) }
                        return global ? !model.isHidden(item) : sections.contains(s)
                    }
                }
            }
            for cat in extCategories where cat == .anime || model.adultAccessible {
                for e in ExtensionHub.shared.extensions(in: cat) {
                    group.addTask { @MainActor in
                        guard let r = try? await ExtensionHub.shared.page(e, mode: "search", query: q, page: 1), !r.items.isEmpty else { return }
                        extHeaders[e.id] = await ExtensionHub.shared.headers(for: e)
                        ext.append((e, r.items))
                    }
                }
            }
            if includeManga {
                group.addTask { @MainActor in
                    let r = (try? await model.manga.search(q, languages: model.mangaLanguage.codes, includeAdult: model.adultAccessible)) ?? []
                    manga = r.filter { !model.isMangaHidden($0) }
                }
            }
            if includeMusic {
                group.addTask { @MainActor in songs = (try? await InnerTube.shared.search(q)) ?? [] }
            }
        }
        searching = false
    }
}

/// Buscador global: todo a la vez (servidores, anime, manga, JAV/H si está desbloqueado y música).
struct GlobalSearchView: View {
    var showsClose = true
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            Group {
                if query.trimmingCharacters(in: .whitespaces).count >= 2 {
                    PanelSearchResults(query: query, sections: AppSection.allCases, extCategories: cats,
                                       includeManga: true, includeMusic: true, global: true)
                } else {
                    EmptyStateView(icon: "sparkle.magnifyingglass", title: "Buscador global",
                                   message: "Películas, series, TV, anime, manga y música a la vez. Escriba al menos 2 letras.")
                        .padding(.top, 60)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Buscar")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Lo que sea…")
            .toolbar { if showsClose { ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } } } }
            .appDestinations()
        }
    }

    private var cats: [ExtensionInfo.Category] {
        model.adultAccessible ? [.anime, .hentai, .jav, .manga] : [.anime]
    }
}
