import SwiftUI

/// Inicio de Música: lo de YouTube Music (canciones directas, «Selección rápida», mixes) mezclado con un enfoque
/// como el de Spotify: filtros arriba, «Recientes», radios de artistas, álbumes y géneros. Más páginas al bajar.
struct MusicHomeView: View {
    @Environment(MusicPlayer.self) private var player
    @State private var account = YTMAccount.shared
    @State private var shelves: [HomeShelf] = []
    @State private var chips: [HomeChip] = []
    @State private var chip: HomeChip?
    @State private var moods: [MoodTile] = []
    @State private var recent: [HomeItem] = []
    @State private var error: String?
    @State private var loading = false
    @State private var showSettings = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                chipBar
                if let error {
                    VStack(spacing: 4) {
                        EmptyStateView(icon: "wifi.exclamationmark", title: "No se pudo cargar el inicio", message: error)
                        Button("Reintentar") { Task { await load() } }.buttonStyle(.borderedProminent)
                    }
                }
                if chip == nil, !recent.isEmpty { recentGrid }
                ForEach(Array(shelves.enumerated()), id: \.element.id) { i, shelf in
                    shelfView(shelf)
                    // Los géneros, después de las primeras filas.
                    if i == 2, chip == nil, !moods.isEmpty { moodRow }
                }
                if !shelves.isEmpty, shelves.count <= 2, chip == nil, !moods.isEmpty { moodRow }
            }
            .padding(.vertical)
        }
        .overlay { if loading && shelves.isEmpty { ProgressView() } }
        .toolbar {
            Button { showSettings = true } label: { Image(systemName: "gearshape") }
        }
        .sheet(isPresented: $showSettings) { MusicSettingsView() }
        .refreshable { await load() }
        .task { if shelves.isEmpty { await load() } }
    }

    // MARK: Filtros y «Recientes»

    private var chipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chipButton("Todo", selected: chip == nil) { chip = nil }
                ForEach(chips) { c in chipButton(c.title, selected: chip == c) { chip = c } }
            }
            .padding(.horizontal)
        }
        .onChange(of: chip) { _, _ in Task { await load(keepChips: true) } }
    }

    private func chipButton(_ t: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .foregroundStyle(selected ? .black : .primary)
                .background(selected ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.1)), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Cuadrícula de 2 columnas con lo último que escuchó (como «Recientes»).
    private var recentGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            ForEach(recent.prefix(8)) { item in
                Button { open(item) } label: {
                    HStack(spacing: 8) {
                        thumb(item).frame(width: 52, height: 52).clipped()
                        Text(title(item)).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }

    private var moodRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Géneros y estados de ánimo").font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(56), spacing: 8), GridItem(.fixed(56), spacing: 8)], spacing: 8) {
                    ForEach(moods) { m in
                        NavigationLink { MoodView(mood: m) } label: {
                            Text(m.title).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(2)
                                .padding(.horizontal, 12)
                                .frame(width: 150, height: 56, alignment: .leading)
                                .background(color(m.color).gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    // MARK: Filas

    @ViewBuilder
    private func shelfView(_ shelf: HomeShelf) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(shelf.title).font(.title3.bold()).padding(.horizontal)
            switch shelf.style {
            case .songs:
                // Canciones directas en columnas de 4 (como «Selección rápida»).
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHGrid(rows: Array(repeating: GridItem(.fixed(56), spacing: 6), count: min(4, shelf.items.count)), spacing: 16) {
                        ForEach(shelf.items) { item in songRow(item).frame(width: 290) }
                    }
                    .padding(.horizontal)
                }
            default:
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(shelf.items) { item in card(item) }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }

    private func songRow(_ item: HomeItem) -> some View {
        Button { open(item) } label: {
            HStack(spacing: 10) {
                thumb(item).frame(width: 50, height: 50).clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(item)).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(subtitle(item)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { menu(item) }
    }

    @ViewBuilder
    private func card(_ item: HomeItem) -> some View {
        let (w, h, round): (CGFloat, CGFloat, Bool) = {
            switch item {
            case .video: return (240, 135, false)
            case .artist: return (130, 130, true)
            default: return (150, 150, false)
            }
        }()
        Button { open(item) } label: {
            VStack(alignment: round ? .center : .leading, spacing: 4) {
                thumb(item)
                    .frame(width: w, height: h)
                    .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 10, style: .continuous)))
                Text(title(item)).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(subtitle(item)).font(.caption).foregroundStyle(.secondary).lineLimit(round ? 1 : 2)
                    .multilineTextAlignment(round ? .center : .leading)
            }
            .frame(width: w)
        }
        .buttonStyle(.plain)
        .contextMenu { menu(item) }
    }

    /// Imagen sin forzar el cuadrado (los vídeos son 16:9): llena el marco y se recorta.
    private func thumb(_ item: HomeItem) -> some View {
        Color.white.opacity(0.06)
            .overlay {
                AsyncImage(url: url(item)) { phase in
                    if let img = phase.image { img.resizable().scaledToFill() } else { Image(systemName: "music.note").foregroundStyle(.secondary) }
                }
            }
            .clipped()
    }

    @ViewBuilder
    private func menu(_ item: HomeItem) -> some View {
        switch item {
        case .song(let s), .video(let s): OnlineSongMenu(song: s)
        case .collection(let c), .album(let c):
            Button { player.playCollection(c) } label: { Label("Reproducir", systemImage: "play") }
            Button { player.playCollection(c, shuffled: true) } label: { Label("Aleatorio", systemImage: "shuffle") }
        case .artist: Button { open(item) } label: { Label("Radio del artista", systemImage: "dot.radiowaves.left.and.right") }
        }
    }

    // MARK: Datos de cada elemento

    private func open(_ item: HomeItem) {
        switch item {
        case .song(let s), .video(let s): player.playRadio(from: s)
        case .collection(let c), .album(let c): player.playCollection(c)
        case .artist(let a):
            Task {
                if let id = try? await InnerTube.shared.artistRadio(a.id) {
                    player.playCollection(OnlineCollection(title: "Radio de \(a.name)", subtitle: a.name, thumbnailURL: a.thumbnailURL, playlistID: id))
                }
            }
        }
    }
    private func title(_ i: HomeItem) -> String {
        switch i {
        case .song(let s), .video(let s): s.title
        case .collection(let c), .album(let c): c.title
        case .artist(let a): a.name
        }
    }
    private func subtitle(_ i: HomeItem) -> String {
        switch i {
        case .song(let s), .video(let s): s.artist
        case .collection(let c), .album(let c): c.subtitle
        case .artist(let a): a.subtitle.isEmpty ? "Artista" : a.subtitle
        }
    }
    private func url(_ i: HomeItem) -> URL? {
        switch i {
        case .song(let s), .video(let s): s.thumbnailURL
        case .collection(let c), .album(let c): c.thumbnailURL
        case .artist(let a): a.thumbnailURL
        }
    }
    private func color(_ argb: UInt32) -> Color {
        Color(red: Double((argb >> 16) & 0xFF) / 255, green: Double((argb >> 8) & 0xFF) / 255, blue: Double(argb & 0xFF) / 255)
    }

    private func load(keepChips: Bool = false) async {
        loading = true
        defer { loading = false }
        do {
            // Con el ahorro de datos (datos móviles), menos páginas extra.
            let page = try await InnerTube.shared.homePage(params: chip?.params, pages: DataSaver.active ? 1 : 4)
            shelves = page.shelves
            if !keepChips || chips.isEmpty { chips = page.chips }
            error = shelves.isEmpty ? "YouTube Music no devolvió contenido." : nil
        } catch {
            // Al cambiar de pestaña o refrescar, SwiftUI cancela la tarea: eso no es un fallo.
            if error.isCancellation { return }
            self.error = error.localizedDescription
        }
        // Deja listas las primeras canciones de la portada: al tocarlas suenan al momento.
        if !DataSaver.active {
            let first = shelves.first { $0.style == .songs }?.items.prefix(3).compactMap { i -> String? in
                if case .song(let s) = i { return s.videoID } else { return nil }
            } ?? []
            Task.detached(priority: .utility) { for id in first { _ = try? await StreamResolver.shared.resolve(videoID: id) } }
        }
        if moods.isEmpty, let m = try? await InnerTube.shared.moods() { moods = m }
        if chip == nil, account.loggedIn {
            var items: [HomeItem] = []
            if let pl = try? await InnerTube.shared.libraryPlaylists() { items += pl.prefix(4).map { .collection($0) } }
            if let h = try? await InnerTube.shared.history() { items += h.prefix(8).map { .song($0) } }
            // Se intercalan listas y canciones, sin repetir.
            var seen = Set<String>()
            recent = items.filter { seen.insert($0.id).inserted }
        }
    }
}

/// Un género o estado de ánimo: sus listas.
struct MoodView: View {
    @Environment(MusicPlayer.self) private var player
    let mood: MoodTile
    @State private var shelves: [HomeShelf] = []
    @State private var loading = true

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                ForEach(shelves) { shelf in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(shelf.title).font(.title3.bold()).padding(.horizontal)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 16) {
                            ForEach(shelf.items) { item in
                                switch item {
                                case .collection(let c), .album(let c):
                                    Button { player.playCollection(c) } label: {
                                        VStack(alignment: .leading, spacing: 4) {
                                            ArtworkView(data: nil, url: c.thumbnailURL, cornerRadius: 10)
                                            Text(c.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                            Text(c.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                default:
                                    EmptyView()
                                }
                            }
                        }
                        .padding(.horizontal)
                    }
                }
            }
            .padding(.vertical)
        }
        .overlay { if loading { ProgressView() } }
        .navigationTitle(mood.title)
        .task {
            shelves = (try? await InnerTube.shared.mood(mood.params)) ?? []
            loading = false
        }
    }
}

extension Error {
    /// Cancelaciones (tarea de SwiftUI o URLSession cancelada): no se muestran como error.
    var isCancellation: Bool {
        if self is CancellationError { return true }
        if let u = self as? URLError, u.code == .cancelled { return true }
        let ns = self as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }
}
