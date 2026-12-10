import SwiftUI

struct DetailView: View {
    let item: MediaItem
    @Environment(AppModel.self) private var model
    @State private var detail: MediaDetail?
    @State private var loading = true
    @State private var error: String?
    @State private var season = 1
    @State private var playing: PlaybackRequest?
    @State private var streamChoice: StreamChoice?
    @State private var resolving = false

    struct StreamChoice: Identifiable { let id = UUID(); let request: PlaybackRequest; let options: [StreamOption] }
    @State private var appear = false
    @State private var expandedPlot = false
    @State private var names: (romaji: String, english: String?)?

    /// Inglés arriba (si es anime y AniList lo tiene); si no, romaji o el nombre del servidor.
    private var mainName: String {
        if let e = names?.english, !e.isEmpty { return e }
        return names?.romaji ?? current.title
    }
    private var altNames: [String] {
        var out: [String] = []
        for n in [names?.romaji, current.title].compactMap({ $0 }) where n.lowercased() != mainName.lowercased() && !out.contains(n) { out.append(n) }
        return out
    }

    private var current: MediaItem { detail?.item ?? item }
    private var seasons: [Int] { (detail?.seasons.keys).map { Array($0).sorted() } ?? [] }
    private var episodes: [Episode] { detail?.seasons[season] ?? [] }
    private let headerHeight: CGFloat = 420

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                StretchyHeader(url: current.backdropURL ?? current.posterURL, height: headerHeight)
                content
                    .padding(.top, -150)
                    .opacity(appear ? 1 : 0)
                    .offset(y: appear ? 0 : 30)
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .scrollIndicators(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let fav = model.isFavorite(current)
                Button { withAnimation(.snappySpring) { model.toggleFavorite(current) } } label: {
                    Image(systemName: fav ? "heart.fill" : "heart")
                        .foregroundStyle(fav ? Theme.accent : .white)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: fav)
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .sensoryFeedback(.impact(weight: .light), trigger: fav)
            }
            ToolbarItem(placement: .topBarTrailing) { AddToPlaylistButton(entry: .media(current)) }
            if let s = model.section(of: item), s == .anime || s == .hentai {
                ToolbarItem(placement: .topBarTrailing) { AniListFavButton(title: current.title, type: .anime) }
            }
        }
        .task {
            // Nombres estándar de AniList solo para anime / hentai (una película cualquiera podría coincidir mal).
            let sec = model.section(of: item)
            if sec == .anime || sec == .hentai, names == nil {
                names = await AniList.shared.standardNames(for: item.title, type: .anime)
            }
        }
        .task {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8).delay(0.05)) { appear = true }
            guard detail == nil else { return }
            do {
                let d = try await model.detail(for: item)
                withAnimation(.smooth) {
                    detail = d
                    season = d.seasons.keys.sorted().first ?? 1
                }
            } catch {
                self.error = error.localizedDescription
            }
            loading = false
        }
        .fullScreenCover(item: $playing) { PlayerScreen(request: $0) }
        .confirmationDialog("Elija stream", isPresented: Binding(get: { streamChoice != nil }, set: { if !$0 { streamChoice = nil } }),
                            titleVisibility: .visible, presenting: streamChoice) { choice in
            ForEach(choice.options.prefix(20)) { o in
                Button(o.title) {
                    var r = choice.request
                    r.url = o.url
                    r.headers = o.headers
                    playing = r
                }
            }
        }
        .overlay {
            if resolving {
                ProgressView("Buscando streams…")
                    .padding(20)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    /// Ficha para JustSet (cover.jpg + metadata.json).
    private var seriesMeta: DownloadManager.SeriesMeta {
        .init(name: current.title, imageUrl: current.posterURL, description: detail?.item.plot ?? current.plot ?? "",
              genres: (detail?.genres ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
    }

    /// Abre el reproductor; si es de Stremio, primero pide los streams y deja elegir.
    private func launch(_ r: PlaybackRequest) {
        guard r.url.scheme == "stremio" else { playing = r; return }
        resolving = true
        Task {
            let options = await model.streamOptions(for: r.url)
            resolving = false
            if options.isEmpty {
                error = "Ningún add-on de Stremio devolvió un stream reproducible. Añada un add-on de streams (por ejemplo uno con su cuenta de TorBox o Put.io)."
            } else if options.count == 1 {
                var x = r
                x.url = options[0].url
                x.headers = options[0].headers
                playing = x
            } else {
                streamChoice = StreamChoice(request: r, options: options)
            }
        }
    }

    // MARK: Contenido

    private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .bottom, spacing: 16) {
                if current.kind != .live {
                    Color.clear
                        .frame(width: 120, height: 180)
                        .overlay(RemoteImage(url: current.posterURL))
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .shadow(color: .black.opacity(0.5), radius: 16, y: 10)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if let s = model.section(of: item) {
                        Label(s.title, systemImage: s.icon)
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(s.gradient, in: Capsule())
                    }
                    Text(mainName)
                        .font(.system(size: 26, weight: .heavy, design: .rounded))
                        .lineLimit(3)
                        .contextMenu { Button { UIPasteboard.general.string = mainName } label: { Label("Copiar nombre", systemImage: "doc.on.doc") } }
                    ForEach(altNames, id: \.self) { n in
                        Text(n).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                            .contextMenu { Button { UIPasteboard.general.string = n } label: { Label("Copiar nombre", systemImage: "doc.on.doc") } }
                    }
                    metaRow
                }
            }
            .padding(.horizontal)

            playButton.padding(.horizontal)

            if current.kind == .movie, let url = current.streamURL, url.scheme?.hasPrefix("http") == true {
                DownloadButton(url: url, title: current.title, headers: model.playbackHeaders(for: current),
                               justSet: model.section(of: item) == .jav ? .jav(title: current.title) : .movie(title: current.title), meta: seriesMeta)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal)
            }

            if let plot = current.plot {
                VStack(alignment: .leading, spacing: 6) {
                    Text(plot)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(expandedPlot ? nil : 4)
                    if plot.count > 200 {
                        Button(expandedPlot ? "Ver menos" : "Ver más") { withAnimation(.smooth) { expandedPlot.toggle() } }
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .padding(.horizontal)
            }

            if let d = detail { credits(d).padding(.horizontal) }

            if loading && current.kind == .series {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(.horizontal)
            }

            if !seasons.isEmpty { episodesSection }
        }
    }

    private var metaRow: some View {
        HStack(spacing: 10) {
            if let year = current.year { Text(year) }
            if let r = current.rating { Label(String(format: "%.1f", r), systemImage: "star.fill").foregroundStyle(.yellow) }
            if let dur = detail?.duration { Text(dur) }
            if let ext = current.containerExtension { Text(ext.uppercased()).font(.caption2.bold()).padding(.horizontal, 6).padding(.vertical, 2).background(Theme.surfaceStrong, in: RoundedRectangle(cornerRadius: 4)) }
        }
        .font(.subheadline.weight(.medium))
        .foregroundStyle(.white.opacity(0.75))
    }

    @ViewBuilder
    private var playButton: some View {
        if let req = primaryRequest {
            let resume = model.progressEntry(for: req.key)
            Button {
                var r = req
                r.startAt = resume?.position ?? 0
                launch(r)
            } label: {
                HStack {
                    Image(systemName: "play.fill")
                    Text(resume != nil ? "Continuar" : (current.kind == .series ? "Ver T\(firstEpisode?.season ?? 1) · E\(firstEpisode?.number ?? 1)" : "Reproducir"))
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .foregroundStyle(.white)
                .shadow(color: Theme.accent.opacity(0.4), radius: 12, y: 6)
            }
            .buttonStyle(PressableStyle())
        }
    }

    private var firstEpisode: Episode? {
        guard let first = seasons.first else { return nil }
        return detail?.seasons[first]?.first
    }

    private var primaryRequest: PlaybackRequest? {
        if current.kind == .series {
            guard let ep = firstEpisode else { return nil }
            return request(for: ep)
        }
        guard let url = current.streamURL else { return nil }
        return PlaybackRequest(key: current.id, url: url, title: current.title, item: current)
    }

    private func request(for ep: Episode) -> PlaybackRequest? {
        let sec = model.section(of: item)
        let episodes = seasons.flatMap { detail?.seasons[$0] ?? [] }
        return Self.request(for: ep, in: episodes, item: current, isAnime: sec == .anime || sec == .hentai, model: model)
    }

    /// Petición de un episodio; su `next` es el episodio que le sigue en la lista (temporada tras temporada).
    private static func request(for ep: Episode, in episodes: [Episode], item: MediaItem, isAnime: Bool, model: AppModel) -> PlaybackRequest? {
        guard let url = ep.streamURL else { return nil }
        var r = PlaybackRequest(key: "\(item.id):ep:\(ep.id)", url: url, title: item.title,
                                subtitle: "T\(ep.season) · E\(ep.number) — \(ep.title)", item: item,
                                anime: isAnime ? AnimeRef(series: item.title, episode: ep.number) : nil)
        if let i = episodes.firstIndex(of: ep), i + 1 < episodes.count {
            let following = episodes[i + 1]
            r.next = NextUp(label: "T\(following.season) · E\(following.number)") {
                guard var n = request(for: following, in: episodes, item: item, isAnime: isAnime, model: model) else { return nil }
                if n.url.scheme == "stremio" {   // Stremio: el primer stream que den sus add-ons
                    guard let option = await model.streamOptions(for: n.url).first else { return nil }
                    n.url = option.url
                    n.headers = option.headers
                }
                return n
            }
        }
        return r
    }

    private func credits(_ d: MediaDetail) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let g = d.genres { creditLine("Género", g) }
            if let c = d.cast { creditLine("Reparto", c) }
            if let dir = d.director { creditLine("Dirección", dir) }
            if let rel = d.releaseDate { creditLine("Estreno", rel) }
        }
        .font(.footnote)
    }

    private func creditLine(_ title: String, _ value: String) -> some View {
        (Text(title + ": ").foregroundStyle(.secondary) + Text(value).foregroundStyle(.white.opacity(0.85)))
            .lineLimit(2)
    }

    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Episodios").font(.title3.bold())
                Spacer()
                if seasons.count > 1 {
                    Menu {
                        ForEach(seasons, id: \.self) { s in
                            Button("Temporada \(s)") { withAnimation(.snappySpring) { season = s } }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("Temporada \(season)")
                            Image(systemName: "chevron.down")
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.surfaceStrong, in: Capsule())
                    }
                }
            }
            .padding(.horizontal)

            LazyVStack(spacing: 12) {
                ForEach(Array(episodes.enumerated()), id: \.element.id) { i, ep in
                    Button {
                        if var r = request(for: ep) {
                            r.startAt = model.progressEntry(for: r.key)?.position ?? 0
                            launch(r)
                        }
                    } label: {
                        EpisodeRow(episode: ep, fallbackImage: current.backdropURL ?? current.posterURL,
                                   progress: model.progressEntry(for: "\(current.id):ep:\(ep.id)")?.fraction)
                    }
                    .buttonStyle(PressableStyle(scale: 0.97))
                    .contextMenu {
                        if let url = ep.streamURL, url.scheme?.hasPrefix("http") == true {
                            let sec = model.section(of: item)
                            DownloadButton(url: url, title: "\(current.title) · Episodio \(ep.number)",
                                           headers: model.playbackHeaders(for: current),
                                           justSet: sec == .anime || sec == .hentai
                                               ? .anime(series: current.title, adult: sec == .hentai, season: ep.season)
                                               : .series(series: current.title, season: ep.season),
                                           episodeName: "Episodio \(ep.number)", meta: seriesMeta)
                        }
                    }
                    .staggered(i)
                }
            }
            .id(season)
            .transition(.opacity.combined(with: .move(edge: .trailing)))
            .padding(.horizontal)
        }
    }
}

struct EpisodeRow: View {
    let episode: Episode
    let fallbackImage: URL?
    var progress: Double?

    var body: some View {
        HStack(spacing: 12) {
            Color.clear
                .frame(width: 140, height: 80)
                .overlay(RemoteImage(url: episode.stillURL ?? fallbackImage, placeholderIcon: "play.rectangle"))
                .overlay {
                    Image(systemName: "play.fill")
                        .font(.caption.bold())
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .overlay(alignment: .bottom) {
                    if let progress, progress > 0 {
                        GeometryReader { geo in
                            Rectangle().fill(Theme.gradient).frame(width: geo.size.width * progress)
                        }
                        .frame(height: 3)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("\(episode.number). \(episode.title)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                if let d = episode.duration { Text(d).font(.caption).foregroundStyle(.secondary) }
                if let p = episode.plot {
                    Text(p).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(8)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Cabecera que se estira al tirar hacia abajo y hace parallax al subir.
struct StretchyHeader: View {
    let url: URL?
    let height: CGFloat

    var body: some View {
        GeometryReader { geo in
            let minY = geo.frame(in: .global).minY
            let stretch = max(0, minY)
            ZStack {
                Color.clear.overlay(RemoteImage(url: url)).clipped()
                LinearGradient(stops: [
                    .init(color: .black.opacity(0.4), location: 0),
                    .init(color: .clear, location: 0.3),
                    .init(color: Theme.background.opacity(0.7), location: 0.7),
                    .init(color: Theme.background, location: 1),
                ], startPoint: .top, endPoint: .bottom)
            }
            .frame(width: geo.size.width, height: height + stretch)
            .offset(y: minY > 0 ? -minY : -minY * 0.4)
        }
        .frame(height: height)
    }
}
