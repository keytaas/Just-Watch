import SwiftUI
import WebKit

/// Sesión de YouTube Music: cookies en el llavero, datos de la cuenta y «me gusta».
@MainActor
@Observable
final class YTMAccount {
    static let shared = YTMAccount()
    private static let key = "ytm.cookies"

    private(set) var account: InnerTube.Account?
    private(set) var loggedIn = false
    /// IDs con «me gusta» conocidos (para pintar el corazón sin pedirlo cada vez).
    private(set) var likedIDs: Set<String> = []
    var error: String?

    private init() {
        let saved = Keychain.get(Self.key)
        loggedIn = saved?.isEmpty == false
        Task {
            await InnerTube.shared.setCookies(saved)
            if loggedIn { await refresh() }
        }
    }

    func save(cookies: String) async {
        Keychain.set(cookies, for: Self.key)
        await InnerTube.shared.setCookies(cookies)
        loggedIn = await InnerTube.shared.isLoggedIn
        if !loggedIn { error = "No se encontró la sesión (falta la cookie SAPISID). Inicie sesión otra vez." }
        await refresh()
    }

    func logout() async {
        Keychain.delete(Self.key)
        await InnerTube.shared.setCookies(nil)
        loggedIn = false
        account = nil
        likedIDs = []
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let google = records.filter { $0.displayName.contains("google") || $0.displayName.contains("youtube") }
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: google)
    }

    func refresh() async {
        guard loggedIn else { return }
        do {
            account = try await InnerTube.shared.account()
            let liked = try await InnerTube.shared.likedSongs()
            likedIDs = Set(liked.map(\.videoID))
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    func isLiked(_ videoID: String) -> Bool { likedIDs.contains(videoID) }

    // MARK: Descargar = añadir a la lista «máster»
    // MeTube está suscrito a esa lista de YouTube y descarga lo que entra; JustSet y Jellyfin lo ordenan.

    private(set) var sentToMaster: Set<String> = []
    private(set) var sending: Set<String> = []
    var notice: String?

    private static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).trimmingCharacters(in: .whitespaces)
    }

    /// Lista elegida en Ajustes de Música (por defecto, la que se llame «máster»).
    var downloadPlaylistTitle: String? = UserDefaults.standard.string(forKey: "ytm.masterTitle")

    func setDownloadPlaylist(_ c: OnlineCollection) {
        UserDefaults.standard.set(c.playlistID, forKey: "ytm.masterPlaylist")
        UserDefaults.standard.set(c.title, forKey: "ytm.masterTitle")
        UserDefaults.standard.set(true, forKey: "ytm.masterPicked")
        downloadPlaylistTitle = c.title
        sentToMaster = []
    }

    /// Busca la lista de descargas (la elegida, o la que se llame «máster»).
    private func masterPlaylistID() async throws -> String {
        if let id = UserDefaults.standard.string(forKey: "ytm.masterPlaylist") { return id }
        let lists = try await InnerTube.shared.libraryPlaylists()
        guard let hit = lists.first(where: { Self.fold($0.title) == "master" }) ?? lists.first(where: { Self.fold($0.title).contains("master") }) else {
            throw NSError(domain: "YTM", code: 1, userInfo: [NSLocalizedDescriptionKey: "No encontré su lista «máster» en YouTube Music. Revise que esté guardada en su biblioteca."])
        }
        UserDefaults.standard.set(hit.playlistID, forKey: "ytm.masterPlaylist")
        UserDefaults.standard.set(hit.title, forKey: "ytm.masterTitle")
        downloadPlaylistTitle = hit.title
        return hit.playlistID
    }

    /// «Descargar» una canción: la añade a la lista máster; MeTube la descarga y Jellyfin la ordena.
    func download(_ videoID: String) {
        guard loggedIn else { notice = "Inicie sesión en YouTube Music (Ajustes de Música) para poder descargar."; return }
        guard !sending.contains(videoID), !sentToMaster.contains(videoID) else { return }
        sending.insert(videoID)
        Task {
            defer { sending.remove(videoID) }
            do {
                let id = try await masterPlaylistID()
                do { try await InnerTube.shared.addToPlaylist(videoID, playlistID: id) } catch {
                    // Si la lista automática cambió de id, se vuelve a buscar una vez (la elegida a mano no se toca).
                    if UserDefaults.standard.bool(forKey: "ytm.masterPicked") { throw error }
                    UserDefaults.standard.removeObject(forKey: "ytm.masterPlaylist")
                    try await InnerTube.shared.addToPlaylist(videoID, playlistID: try await masterPlaylistID())
                }
                sentToMaster.insert(videoID)
            } catch {
                notice = error.localizedDescription
            }
        }
    }

    func toggleLike(_ videoID: String) {
        guard loggedIn else { return }
        let like = !likedIDs.contains(videoID)
        if like { likedIDs.insert(videoID) } else { likedIDs.remove(videoID) }
        Task {
            do { try await InnerTube.shared.rate(videoID, like: like) } catch {
                if like { likedIDs.remove(videoID) } else { likedIDs.insert(videoID) }
                self.error = error.localizedDescription
            }
        }
    }
}

// MARK: - Inicio de sesión

/// Página de Google dentro de la app; al volver a music.youtube.com se guardan las cookies.
struct YTMLoginView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showPaste = false
    @State private var pasted = ""

    var body: some View {
        NavigationStack {
            YTMLoginWeb { cookies in
                Task {
                    await YTMAccount.shared.save(cookies: cookies)
                    dismiss()
                }
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("YouTube Music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button { showPaste = true } label: { Label("Pegar cookies", systemImage: "doc.on.clipboard") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .alert("Pegar cookies", isPresented: $showPaste) {
                TextField("SAPISID=…; SID=…", text: $pasted)
                Button("Guardar") {
                    let c = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { await YTMAccount.shared.save(cookies: c); dismiss() }
                }
                Button("Cancelar", role: .cancel) {}
            } message: {
                Text("Solo si Google no le deja entrar aquí: copie el valor de la cabecera Cookie de music.youtube.com desde su navegador.")
            }
        }
    }
}

private struct YTMLoginWeb: UIViewRepresentable {
    var onCookies: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCookies: onCookies) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: config)
        // Google rechaza los WebView «desconocidos»; se presenta como Safari de iPhone.
        web.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        let url = URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&uilel=3&hl=es&continue=https%3A%2F%2Fmusic.youtube.com%2F")!
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        /// Google a veces abre ventanas nuevas: se cargan en la misma vista en vez de perderse.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }

        let onCookies: (String) -> Void
        private var done = false
        init(onCookies: @escaping (String) -> Void) { self.onCookies = onCookies }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !done, webView.url?.host?.hasSuffix("music.youtube.com") == true else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                let yt = cookies.filter { $0.domain.hasSuffix("youtube.com") }
                guard yt.contains(where: { $0.name == "SAPISID" || $0.name == "__Secure-3PAPISID" }) else { return }
                var seen = Set<String>()
                let header = yt.filter { seen.insert($0.name).inserted }.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
                DispatchQueue.main.async {
                    guard !self.done else { return }
                    self.done = true
                    self.onCookies(header)
                }
            }
        }
    }
}

// MARK: - Pantallas de la cuenta

/// Tarjeta de la cuenta (ajustes de Música).
struct YTMAccountSection: View {
    @State private var ytm = YTMAccount.shared
    @Binding var showLogin: Bool

    var body: some View {
        Section {
            if ytm.loggedIn {
                HStack(spacing: 12) {
                    ArtworkView(data: nil, url: ytm.account?.photo, cornerRadius: 22).frame(width: 44, height: 44)
                    VStack(alignment: .leading) {
                        Text(ytm.account?.name ?? "Sesión iniciada").font(.headline)
                        if let h = ytm.account?.handle { Text(h).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                NavigationLink { YTMDownloadPlaylistPicker() } label: {
                    LabeledContent("Lista de descargas", value: ytm.downloadPlaylistTitle ?? "máster")
                }
                Button("Cerrar sesión", role: .destructive) { Task { await ytm.logout() } }
            } else {
                Button { showLogin = true } label: { Label("Iniciar sesión con Google", systemImage: "person.crop.circle.badge.plus") }
            }
            if let e = ytm.error { Text(e).font(.caption).foregroundStyle(.orange) }
        } header: {
            Text("Cuenta de YouTube Music")
        } footer: {
            Text("Con la sesión iniciada verá sus listas, «Me gusta» e historial, el inicio será el suyo y lo que escuche aquí quedará en su historial. «Descargar» añade la canción a la lista de descargas; MeTube la baja.")
        }
    }
}

/// Lista de canciones de la cuenta (Me gusta, historial o una lista).
struct YTMSongsScreen: View {
    enum Kind: Hashable { case liked, history, playlist(OnlineCollection) }
    let kind: Kind
    @Environment(MusicPlayer.self) private var player
    @State private var songs: [OnlineSong] = []
    @State private var error: String?
    @State private var loading = true

    private var title: String {
        switch kind {
        case .liked: "Me gusta"
        case .history: "Historial"
        case .playlist(let c): c.title
        }
    }

    var body: some View {
        List {
            if !songs.isEmpty {
                HStack {
                    Button { player.play(songs.map(\.queueItem)) } label: { Label("Reproducir", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    Button { player.play(songs.map(\.queueItem), shuffled: true) } label: { Label("Aleatorio", systemImage: "shuffle").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                }
                .listRowSeparator(.hidden)
            }
            ForEach(Array(songs.enumerated()), id: \.offset) { i, song in
                OnlineSongRow(song: song)
                    .onTapGesture { player.play(songs.map(\.queueItem), startAt: i) }
            }
        }
        .listStyle(.plain)
        .overlay {
            if loading { ProgressView() }
            else if let error { ContentUnavailableView("No se pudo cargar", systemImage: "wifi.exclamationmark", description: Text(error)) }
            else if songs.isEmpty { ContentUnavailableView("Vacío", systemImage: "music.note") }
        }
        .navigationTitle(title)
        .refreshable { await load() }
        .task { if songs.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            switch kind {
            case .liked: songs = try await InnerTube.shared.likedSongs()
            case .history: songs = try await InnerTube.shared.history()
            case .playlist(let c): songs = try await InnerTube.shared.playlistSongs(c.playlistID)
            }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Bloque «YouTube Music» dentro de Listas.
struct YTMLibrarySection: View {
    @State private var ytm = YTMAccount.shared
    @State private var playlists: [OnlineCollection] = []
    @Binding var showLogin: Bool

    var body: some View {
        Section("YouTube Music") {
            if ytm.loggedIn {
                NavigationLink { YTMSongsScreen(kind: .liked) } label: { Label("Me gusta", systemImage: "hand.thumbsup.fill") }
                NavigationLink { YTMSongsScreen(kind: .history) } label: { Label("Historial", systemImage: "clock.arrow.circlepath") }
                NavigationLink { YTMStatsScreen() } label: { Label("Estadísticas", systemImage: "chart.bar.fill") }
                ForEach(playlists) { c in
                    NavigationLink { YTMSongsScreen(kind: .playlist(c)) } label: {
                        HStack(spacing: 12) {
                            PlaylistCover(collection: c).frame(width: 40, height: 40)
                            VStack(alignment: .leading) {
                                Text(c.title).lineLimit(1)
                                Text(c.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
            } else {
                Button { showLogin = true } label: { Label("Iniciar sesión para ver sus listas", systemImage: "person.crop.circle.badge.plus") }
            }
        }
        .task(id: ytm.loggedIn) {
            guard ytm.loggedIn else { playlists = []; return }
            playlists = (try? await InnerTube.shared.libraryPlaylists()) ?? []
        }
    }
}

/// Pulgar de «me gusta» en YouTube Music para la canción actual.
struct YTMLikeButton: View {
    let videoID: String
    @State private var ytm = YTMAccount.shared

    var body: some View {
        if ytm.loggedIn {
            let liked = ytm.isLiked(videoID)
            Button { ytm.toggleLike(videoID) } label: {
                Image(systemName: liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .foregroundStyle(liked ? Color.accentColor : .secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: liked)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: liked)
        }
    }
}

/// Botón «Descargar»: añade la canción a la lista máster de YouTube (MeTube la baja).
struct YTMDownloadButton: View {
    let videoID: String
    @State private var ytm = YTMAccount.shared

    var body: some View {
        if ytm.loggedIn {
            let done = ytm.sentToMaster.contains(videoID)
            Button { ytm.download(videoID) } label: {
                if ytm.sending.contains(videoID) {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: done ? "checkmark.circle.fill" : "arrow.down.circle")
                        .foregroundStyle(done ? Color.accentColor : .secondary)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .disabled(done)
            .sensoryFeedback(.success, trigger: done)
            .alert("Descargar", isPresented: Binding(get: { ytm.notice != nil }, set: { if !$0 { ytm.notice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(ytm.notice ?? "") }
        }
    }
}

/// Elegir a qué lista de YouTube Music van las descargas (la que sigue MeTube).
struct YTMDownloadPlaylistPicker: View {
    @State private var ytm = YTMAccount.shared
    @State private var lists: [OnlineCollection] = []
    @State private var loading = true
    @State private var error: String?

    var body: some View {
        List {
            if loading { ProgressView().frame(maxWidth: .infinity) }
            if let error { Text(error).foregroundStyle(.orange) }
            ForEach(lists) { c in
                Button { ytm.setDownloadPlaylist(c) } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(c.title).foregroundStyle(.primary)
                            if !c.subtitle.isEmpty { Text(c.subtitle).font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        if ytm.downloadPlaylistTitle == c.title { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    }
                }
            }
        }
        .navigationTitle("Lista de descargas")
        .task {
            do { lists = try await InnerTube.shared.libraryPlaylists() } catch { self.error = error.localizedDescription }
            loading = false
        }
    }
}

/// Portada de una lista: la suya o, si YouTube no da ninguna, un mosaico con sus 4 primeras canciones.
struct PlaylistCover: View {
    let collection: OnlineCollection
    @State private var thumbs: [URL] = []

    var body: some View {
        Group {
            if let u = collection.thumbnailURL {
                ArtworkView(data: nil, url: u, cornerRadius: 6)
            } else if thumbs.count >= 4 {
                Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow { cell(thumbs[0]); cell(thumbs[1]) }
                    GridRow { cell(thumbs[2]); cell(thumbs[3]) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                ArtworkView(data: nil, url: thumbs.first, cornerRadius: 6)
            }
        }
        .task(id: collection.playlistID) {
            guard collection.thumbnailURL == nil, thumbs.isEmpty else { return }
            let songs = (try? await InnerTube.shared.playlistSongs(collection.playlistID)) ?? []
            thumbs = Array(songs.compactMap(\.thumbnailURL).prefix(4))
        }
    }

    private func cell(_ u: URL) -> some View {
        Color.clear.aspectRatio(1, contentMode: .fit).overlay(ArtworkView(data: nil, url: u, cornerRadius: 0)).clipped()
    }
}

/// Estadísticas de escucha según el historial de YouTube Music (como en el PC).
struct YTMStatsScreen: View {
    @State private var history: [OnlineSong]?
    @State private var likedCount: Int?

    private var topArtists: [(name: String, count: Int, thumb: URL?)] {
        var counts: [String: (Int, URL?)] = [:]
        for s in history ?? [] {
            for a in s.artist.components(separatedBy: CharacterSet(charactersIn: ",&")).map({ $0.trimmingCharacters(in: .whitespaces) }) where !a.isEmpty {
                counts[a] = ((counts[a]?.0 ?? 0) + 1, counts[a]?.1 ?? s.thumbnailURL)
            }
        }
        return Array(counts.map { (name: $0.key, count: $0.value.0, thumb: $0.value.1) }.sorted { $0.count > $1.count }.prefix(10))
    }

    var body: some View {
        List {
            if let history {
                Section {
                    HStack {
                        stat("\(history.count)", "reproducciones recientes")
                        stat(topArtists.first?.name ?? "—", "artista más escuchado")
                        stat(likedCount.map(String.init) ?? "…", "canciones que le gustan")
                    }
                }
                Section {
                    let top = topArtists
                    let maxCount = max(top.first?.count ?? 1, 1)
                    ForEach(top, id: \.name) { a in
                        HStack(spacing: 12) {
                            ArtworkView(data: nil, url: a.thumb, cornerRadius: 20).frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack { Text(a.name).lineLimit(1); Spacer(); Text("\(a.count)").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                                GeometryReader { g in
                                    Capsule().fill(Theme.gradient).frame(width: g.size.width * CGFloat(a.count) / CGFloat(maxCount))
                                }
                                .frame(height: 5)
                            }
                        }
                    }
                } header: {
                    Text("Artistas más escuchados")
                } footer: {
                    Text("Según el historial que guarda YouTube Music.")
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("Estadísticas")
        .task {
            history = (try? await InnerTube.shared.history()) ?? []
            likedCount = (try? await InnerTube.shared.likedSongs())?.count
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }
}
