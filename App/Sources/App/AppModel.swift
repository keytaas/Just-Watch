import SwiftUI
import Observation
import LocalAuthentication

@MainActor
@Observable
final class AppModel {
    // MARK: Estado persistente
    var sources: [SourceConfig] = Store.load([SourceConfig].self, key: Store.Keys.sources) ?? [] {
        didSet { Store.save(sources, key: Store.Keys.sources) }
    }
    var overrides: [String: AppSection] = Store.load([String: AppSection].self, key: Store.Keys.overrides) ?? [:] {
        didSet { Store.save(overrides, key: Store.Keys.overrides); rebuildSections() }
    }
    var favorites: [MediaItem] = Store.load([MediaItem].self, key: Store.Keys.favorites) ?? [] {
        didSet { Store.save(favorites, key: Store.Keys.favorites) }
    }
    var progress: [ProgressEntry] = Store.load([ProgressEntry].self, key: Store.Keys.progress) ?? [] {
        didSet { Store.save(progress, key: Store.Keys.progress); refreshWidget() }
    }
    var showAdult: Bool = UserDefaults.standard.object(forKey: Store.Keys.showAdult) as? Bool ?? true {
        didSet { UserDefaults.standard.set(showAdult, forKey: Store.Keys.showAdult) }
    }
    var lockAdult: Bool = UserDefaults.standard.bool(forKey: Store.Keys.lockAdult) {
        didSet { UserDefaults.standard.set(lockAdult, forKey: Store.Keys.lockAdult) }
    }
    var adultOnHome: Bool = UserDefaults.standard.bool(forKey: Store.Keys.adultOnHome) {
        didSet { UserDefaults.standard.set(adultOnHome, forKey: Store.Keys.adultOnHome) }
    }

    // MARK: Favoritos de fuentes integradas y listas propias
    var extFavorites: [SavedEntry] = Store.load([SavedEntry].self, key: "ext.favorites.v1") ?? [] {
        didSet { Store.save(extFavorites, key: "ext.favorites.v1") }
    }
    var playlists: [UserPlaylist] = Store.load([UserPlaylist].self, key: "playlists.v1") ?? [] {
        didSet { Store.save(playlists, key: "playlists.v1") }
    }

    // MARK: Manga
    @ObservationIgnored let manga: MangaProvider = MangaDexProvider()
    var mangaFavorites: [MangaSummary] = Store.load([MangaSummary].self, key: "manga.favorites.v1") ?? [] {
        didSet { Store.save(mangaFavorites, key: "manga.favorites.v1") }
    }
    var mangaProgress: [MangaProgress] = Store.load([MangaProgress].self, key: "manga.progress.v1") ?? [] {
        didSet { Store.save(mangaProgress, key: "manga.progress.v1") }
    }
    var readChapters: Set<String> = Store.load(Set<String>.self, key: "manga.read.v1") ?? [] {
        didSet { Store.save(readChapters, key: "manga.read.v1") }
    }
    /// Episodios y capítulos de fuentes integradas ya vistos o leídos ("ext:<id>:<url>").
    var watchedKeys: Set<String> = Store.load(Set<String>.self, key: "ext.watched.v1") ?? [] {
        didSet { Store.save(watchedKeys, key: "ext.watched.v1") }
    }
    var mangaLanguage: MangaLanguage = Store.load(MangaLanguage.self, key: "manga.language.v1") ?? .spanishFirst {
        didSet { Store.save(mangaLanguage, key: "manga.language.v1") }
    }
    var mangaDataSaver: Bool = UserDefaults.standard.bool(forKey: "manga.dataSaver") {
        didSet { UserDefaults.standard.set(mangaDataSaver, forKey: "manga.dataSaver") }
    }

    // MARK: Estado en memoria
    var adultUnlocked = false
    /// Pestaña abierta y búsqueda pedida desde otra pantalla (p. ej. «Ver ahora» del carrusel).
    var tab = 0
    var searchRequest: String?

    /// Abre el buscador global con un texto.
    func search(_ q: String) {
        searchRequest = q
        tab = 2
    }
    private(set) var isLoading = false
    private(set) var hasLoaded = false
    private(set) var errors: [String] = []
    private(set) var categoriesBySection: [AppSection: [MediaCategory]] = [:]
    private(set) var featured: [MediaItem] = []
    private(set) var allCategories: [MediaCategory] = []

    @ObservationIgnored private var providers: [UUID: MediaSource] = [:]
    @ObservationIgnored private var itemCache: [String: [MediaItem]] = [:]
    @ObservationIgnored private var sectionByCategoryID: [String: AppSection] = [:]

    // MARK: Fuentes

    func provider(for config: SourceConfig) -> MediaSource? {
        if let p = providers[config.id] { return p }
        let p = try? SourceFactory.make(config, password: Keychain.get(config.passwordKey))
        providers[config.id] = p
        return p
    }

    /// Prueba la fuente y, si responde, la guarda.
    func addSource(_ config: SourceConfig, password: String) async throws -> AccountInfo? {
        let source = try SourceFactory.make(config, password: password)
        let info = try await source.validate()
        if config.kind.needsCredentials { Keychain.set(password, for: config.passwordKey) }
        providers[config.id] = source
        if let i = sources.firstIndex(where: { $0.id == config.id }) { sources[i] = config } else { sources.append(config) }
        Task { await refresh(force: true) }
        return info
    }

    func removeSource(_ config: SourceConfig) {
        sources.removeAll { $0.id == config.id }
        providers[config.id] = nil
        Keychain.delete(config.passwordKey)
        favorites.removeAll { $0.sourceID == config.id }
        progress.removeAll { $0.item.sourceID == config.id }
        SyncCenter.shared.forget(source: config.id)
        Task { await refresh(force: true) }
    }

    func sourceName(for id: UUID) -> String {
        sources.first { $0.id == id }?.name ?? ""
    }

    // MARK: Catálogo

    func refresh(force: Bool = false) async {
        if isLoading || (hasLoaded && !force) { return }
        isLoading = true
        errors = []
        if force { itemCache = [:] }
        var collected: [MediaCategory] = []
        for config in sources {
            guard let p = provider(for: config) else {
                errors.append("\(config.name): \(SourceError.notSupported.localizedDescription)")
                continue
            }
            for kind in [MediaKind.live, .movie, .series] {
                do { collected += try await p.categories(kind: kind) }
                catch { errors.append("\(config.name) · \(kind.label): \(error.localizedDescription)") }
            }
        }
        allCategories = collected
        rebuildSections()
        hasLoaded = true
        isLoading = false
        await loadFeatured()
    }

    private func rebuildSections() {
        var map: [AppSection: [MediaCategory]] = [:]
        var lookup: [String: AppSection] = [:]
        for c in allCategories {
            let s = section(of: c)
            map[s, default: []].append(c)
            lookup[c.id] = s
        }
        categoriesBySection = map
        sectionByCategoryID = lookup
    }

    func section(of category: MediaCategory) -> AppSection {
        overrides[category.id] ?? SectionClassifier.section(for: category)
    }

    /// Widget «Continuar viendo»: sin +18 si está oculto o protegido.
    func refreshWidget() {
        let hide = !showAdult || lockAdult
        ContinueWidgetWriter.update(progress) { [weak self] e in hide && (self?.section(of: e.item)?.isAdult ?? false) }
    }

    func section(of item: MediaItem) -> AppSection? {
        item.categoryKey.flatMap { sectionByCategoryID[$0] }
    }

    func categories(in section: AppSection) -> [MediaCategory] {
        categoriesBySection[section] ?? []
    }

    /// Apartados que se muestran (Manga siempre aparece aunque esté vacío).
    var visibleSections: [AppSection] {
        AppSection.allCases.filter { s in
            if s.isAdult && !showAdult { return false }
            if s == .manga || s == .hentai || s == .jav { return true }
            return !(categoriesBySection[s] ?? []).isEmpty
        }
    }

    var adultAccessible: Bool { showAdult && (!lockAdult || adultUnlocked) }

    /// Si un elemento debe ocultarse (sección H bloqueada u oculta).
    func isHidden(_ item: MediaItem) -> Bool {
        // Lo que viene de las fuentes integradas (todas +18) se trata como H.
        if item.sourceID == extensionSourceID { return !adultAccessible }
        guard section(of: item)?.isAdult == true else { return false }
        return !adultAccessible
    }

    struct HomeRow: Identifiable, Hashable {
        var id: String { category.id }
        var category: MediaCategory
        var section: AppSection
    }

    var homeRows: [HomeRow] {
        let order: [AppSection] = [.anime, .movies, .series, .hentai, .jav, .live, .other]
        return order.flatMap { s -> [HomeRow] in
            if s.isAdult && !(adultOnHome && adultAccessible) { return [] }
            let limit = s == .live ? 2 : 4
            return categories(in: s).prefix(limit).map { HomeRow(category: $0, section: s) }
        }
    }

    func items(in category: MediaCategory) async throws -> [MediaItem] {
        if let cached = itemCache[category.id] { return cached }
        guard let config = sources.first(where: { $0.id == category.sourceID }), let p = provider(for: config) else { return [] }
        let items = try await p.items(in: category)
        itemCache[category.id] = items
        return items
    }

    func detail(for item: MediaItem) async throws -> MediaDetail {
        guard let config = sources.first(where: { $0.id == item.sourceID }), let p = provider(for: config) else {
            return MediaDetail(item: item)
        }
        return try await p.detail(for: item)
    }

    /// Cabeceras para reproducir algo de una fuente (WebDAV necesita usuario y contraseña).
    func playbackHeaders(for item: MediaItem) -> [String: String] {
        guard let config = sources.first(where: { $0.id == item.sourceID }), let p = provider(for: config) else { return [:] }
        return p.playbackHeaders(for: item)
    }

    /// Streams de Stremio para una URL `stremio://tipo/id`, preguntando a todos los add-ons añadidos.
    func streamOptions(for url: URL) async -> [StreamOption] {
        guard url.scheme == "stremio", let type = url.host else { return [] }
        let id = String(url.path.dropFirst())
        let addons = sources.filter { $0.kind == .stremio }.compactMap { provider(for: $0) as? StremioSource }
        return await withTaskGroup(of: [StreamOption].self) { group in
            for a in addons { group.addTask { await a.streams(type: type, id: id) } }
            var all: [StreamOption] = []
            for await r in group { all += r }
            return all
        }
    }

    /// Listas de Jellyfin (para la pestaña Música).
    func jellyfinPlaylists() async -> [(source: JellyfinSource, id: String, name: String)] {
        var out: [(source: JellyfinSource, id: String, name: String)] = []
        for config in sources where config.kind == .jellyfin {
            guard let p = provider(for: config) as? JellyfinSource, let lists = try? await p.playlists() else { continue }
            out += lists.map { (source: p, id: $0.id, name: $0.name) }
        }
        return out
    }

    func search(_ query: String) async -> [MediaItem] {
        var out: [MediaItem] = []
        for config in sources {
            guard let p = provider(for: config) else { continue }
            if let r = try? await p.search(query) { out += r }
        }
        return out.filter { !isHidden($0) }
    }

    private func loadFeatured() async {
        let pool = categories(in: .anime).prefix(2) + categories(in: .movies).prefix(2) + categories(in: .series).prefix(2)
        var picks: [MediaItem] = []
        for c in pool {
            guard let items = try? await self.items(in: c) else { continue }
            picks += items.filter { $0.posterURL != nil || $0.backdropURL != nil }.prefix(3)
        }
        withAnimation(.smooth) { featured = Array(picks.shuffled().prefix(8)) }
    }

    // MARK: Favoritos y progreso

    func isFavorite(_ item: MediaItem) -> Bool { favorites.contains { $0.id == item.id } }

    func toggleFavorite(_ item: MediaItem) {
        if let i = favorites.firstIndex(where: { $0.id == item.id }) {
            favorites.remove(at: i)
            SyncCenter.shared.noteFavorite(item, removed: true)
        } else {
            favorites.insert(item, at: 0)
            SyncCenter.shared.noteFavorite(item, removed: false)
        }
    }

    func progressEntry(for key: String) -> ProgressEntry? { progress.first { $0.key == key } }

    func saveProgress(_ request: PlaybackRequest, position: Double, duration: Double) {
        guard !request.isLive, duration > 30, position > 5 else { return }
        if let a = request.anime, position / duration > 0.85 {
            AniList.shared.track(title: a.series, number: a.episode, type: .anime)
        }
        SyncCenter.shared.noteProgress(request, position: position, duration: duration)
        if position / duration > 0.85, !watchedKeys.contains(request.key) { watchedKeys.insert(request.key) }
        progress.removeAll { $0.key == request.key }
        if position / duration > 0.95 { return }
        progress.insert(ProgressEntry(key: request.key, item: request.item, url: request.url, title: request.title,
                                      subtitle: request.subtitle, position: position, duration: duration, updatedAt: .now,
                                      headers: request.headers.isEmpty ? nil : request.headers, anime: request.anime), at: 0)
        if progress.count > 40 { progress.removeLast(progress.count - 40) }
    }

    /// «Quitar» de Continuar viendo (también en el PC si se sincroniza).
    func removeProgress(_ entry: ProgressEntry) {
        progress.removeAll { $0.key == entry.key }
        SyncCenter.shared.noteRemoved(entry)
    }

    var continueWatching: [ProgressEntry] { progress.filter { !isHidden($0.item) } }

    // MARK: Bloqueo H

    func unlockAdult() async {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            withAnimation(.smooth) { adultUnlocked = true }
            return
        }
        if (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Desbloquear la sección H")) == true {
            withAnimation(.smooth) { adultUnlocked = true }
        }
    }

    func clearImageCache() async { await ImageLoader.shared.clear() }

    // MARK: Manga

    func isMangaHidden(_ m: MangaSummary) -> Bool { m.isAdult && !adultAccessible }

    func isMangaFavorite(_ m: MangaSummary) -> Bool { mangaFavorites.contains { $0.id == m.id } }

    func toggleMangaFavorite(_ m: MangaSummary) {
        if let i = mangaFavorites.firstIndex(where: { $0.id == m.id }) { mangaFavorites.remove(at: i) }
        else { mangaFavorites.insert(m, at: 0) }
    }

    // MARK: Fuentes integradas y listas

    func isExtFavorite(_ e: ExtensionInfo, _ it: ExtItem) -> Bool {
        let id = SavedEntry.ext(e, it).id
        return extFavorites.contains { $0.id == id }
    }

    func toggleExtFavorite(_ e: ExtensionInfo, _ it: ExtItem) {
        let entry = SavedEntry.ext(e, it)
        if let i = extFavorites.firstIndex(where: { $0.id == entry.id }) {
            extFavorites.remove(at: i)
            SyncCenter.shared.noteExtFavorite(entry, removed: true)
        } else {
            extFavorites.insert(entry, at: 0)
            SyncCenter.shared.noteExtFavorite(entry, removed: false)
        }
    }

    /// Si una entrada guardada debe ocultarse (contenido +18 bloqueado).
    func isHidden(_ entry: SavedEntry) -> Bool {
        switch entry.kind {
        case .media: entry.media.map { isHidden($0) } ?? true
        case .manga: entry.manga.map { isMangaHidden($0) } ?? true
        case .ext: !adultAccessible && !["anime", "mangaGeneral"].contains(entry.extCategory ?? "")
        }
    }

    /// «Me gusta»: favoritos de fuentes integradas y de servidores en una sola lista.
    var likedEntries: [SavedEntry] {
        (extFavorites + favorites.map(SavedEntry.media)).filter { !isHidden($0) }
    }

    /// Etiqueta corta con la fuente de una entrada guardada.
    func sourceTag(of e: SavedEntry) -> String? {
        switch e.kind {
        case .media: e.media.flatMap { m in sources.first { $0.id == m.sourceID }?.name }
        case .manga: "MangaDex"
        case .ext: e.extID.flatMap { id in ExtensionHub.shared.builtins.first { $0.id == id }?.name }
        }
    }

    @discardableResult
    func createPlaylist(_ name: String, with entry: SavedEntry? = nil) -> UUID {
        var p = UserPlaylist(name: name)
        if let entry { p.entries = [entry] }
        playlists.insert(p, at: 0)
        return p.id
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = name
    }

    func deletePlaylist(_ id: UUID) { playlists.removeAll { $0.id == id } }

    func playlist(_ id: UUID, contains entry: SavedEntry) -> Bool {
        playlists.first { $0.id == id }?.entries.contains { $0.id == entry.id } ?? false
    }

    func togglePlaylist(_ id: UUID, entry: SavedEntry) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        if let j = playlists[i].entries.firstIndex(where: { $0.id == entry.id }) { playlists[i].entries.remove(at: j) }
        else { playlists[i].entries.append(entry) }
    }

    func removeEntries(_ id: UUID, at offsets: IndexSet) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].entries.remove(atOffsets: offsets)
    }

    func moveEntries(_ id: UUID, from: IndexSet, to: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].entries.move(fromOffsets: from, toOffset: to)
    }

    func readingProgress(for m: MangaSummary) -> MangaProgress? { mangaProgress.first { $0.manga.id == m.id } }

    func saveMangaProgress(_ m: MangaSummary, chapter: MangaChapter, page: Int, pageCount: Int) {
        if pageCount > 0, page + 1 >= max(1, Int(Double(pageCount) * 0.9)),
           let n = chapter.number.flatMap({ Double($0) }).map({ Int($0) }) {
            AniList.shared.track(title: m.title, number: n, type: .manga)
        }
        mangaProgress.removeAll { $0.manga.id == m.id }
        mangaProgress.insert(MangaProgress(manga: m, chapterID: chapter.id, chapterLabel: chapter.label,
                                           page: page, pageCount: pageCount, updatedAt: .now), at: 0)
        if mangaProgress.count > 40 { mangaProgress.removeLast(mangaProgress.count - 40) }
        if pageCount > 0 && page >= pageCount - 1 { readChapters.insert(chapter.id) }
    }

    var continueReading: [MangaProgress] { mangaProgress.filter { !isMangaHidden($0.manga) } }
}
