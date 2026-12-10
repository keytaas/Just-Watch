import Foundation

/// Fuente Xtream Codes (player_api.php).
final class XtreamSource: MediaSource {
    let config: SourceConfig
    private let password: String
    private let base: URL
    private let session: URLSession
    private var searchIndex: [MediaItem]?

    init(config: SourceConfig, password: String) throws {
        guard let url = Self.normalize(config.serverURL) else { throw SourceError.invalidURL }
        self.config = config
        self.password = password
        self.base = url
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.httpAdditionalHeaders = ["User-Agent": config.extra["userAgent"] ?? "JustWatch/1.0 (iOS)"]
        self.session = URLSession(configuration: cfg)
    }

    /// Acepta "midominio.com:8080", "http://x/player_api.php?...", etc.
    static func normalize(_ raw: String) -> URL? {
        var t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        if !t.lowercased().hasPrefix("http") { t = "http://" + t }
        for marker in ["/player_api.php", "/get.php", "/panel_api.php"] {
            if let r = t.range(of: marker) { t = String(t[..<r.lowerBound]) }
        }
        while t.hasSuffix("/") { t.removeLast() }
        guard let url = URL(string: t), url.host != nil else { return nil }
        return url
    }

    // MARK: - API

    private func call(_ action: String?, _ params: [String: String] = [:]) async throws -> Any {
        guard var comps = URLComponents(url: base.appendingPathComponent("player_api.php"), resolvingAgainstBaseURL: false) else {
            throw SourceError.invalidURL
        }
        var query = [URLQueryItem(name: "username", value: config.username),
                     URLQueryItem(name: "password", value: password)]
        if let action { query.append(URLQueryItem(name: "action", value: action)) }
        query += params.map { URLQueryItem(name: $0.key, value: $0.value) }
        comps.queryItems = query
        guard let url = comps.url else { throw SourceError.invalidURL }

        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 { throw SourceError.unauthorized }
            if !(200..<300).contains(http.statusCode) { throw SourceError.http(http.statusCode) }
        }
        if data.isEmpty { return [Any]() }
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw SourceError.badResponse
        }
    }

    func validate() async throws -> AccountInfo? {
        guard let root = J.dict(try await call(nil)), let user = J.dict(root["user_info"]) else {
            throw SourceError.unauthorized
        }
        guard J.int(user["auth"]) == 1 else { throw SourceError.unauthorized }
        let exp = J.double(user["exp_date"]).map { Date(timeIntervalSince1970: $0) }
        return AccountInfo(status: J.str(user["status"]),
                           expiresAt: exp,
                           activeConnections: J.int(user["active_cons"]),
                           maxConnections: J.int(user["max_connections"]))
    }

    func categories(kind: MediaKind) async throws -> [MediaCategory] {
        let action: String
        switch kind {
        case .live: action = "get_live_categories"
        case .movie: action = "get_vod_categories"
        case .series: action = "get_series_categories"
        case .episode: return []
        }
        return J.array(try await call(action)).compactMap { d in
            guard let id = J.str(d["category_id"]) else { return nil }
            return MediaCategory(sourceID: config.id, remoteID: id, kind: kind, name: J.str(d["category_name"]) ?? "Sin nombre")
        }
    }

    func items(in category: MediaCategory) async throws -> [MediaItem] {
        try await fetchItems(kind: category.kind, categoryID: category.remoteID)
    }

    private func fetchItems(kind: MediaKind, categoryID: String?) async throws -> [MediaItem] {
        let action: String
        switch kind {
        case .live: action = "get_live_streams"
        case .movie: action = "get_vod_streams"
        case .series: action = "get_series"
        case .episode: return []
        }
        var params: [String: String] = [:]
        if let categoryID { params["category_id"] = categoryID }
        return J.array(try await call(action, params)).compactMap { parseItem($0, kind: kind) }
    }

    private func parseItem(_ d: [String: Any], kind: MediaKind) -> MediaItem? {
        guard let rid = J.str(d[kind == .series ? "series_id" : "stream_id"]) else { return nil }
        let poster = kind == .series ? (J.url(d["cover"]) ?? J.url(d["stream_icon"])) : (J.url(d["stream_icon"]) ?? J.url(d["cover"]))
        let year = J.str(d["year"]) ?? J.str(d["releaseDate"]).map { String($0.prefix(4)) }
        var item = MediaItem(
            id: "\(config.id.uuidString):\(kind.rawValue):\(rid)",
            sourceID: config.id,
            remoteID: rid,
            kind: kind,
            title: J.str(d["name"]) ?? J.str(d["title"]) ?? "Sin título",
            posterURL: poster,
            backdropURL: J.firstURL(d["backdrop_path"]),
            categoryID: J.str(d["category_id"]),
            rating: J.double(d["rating"]).flatMap { $0 > 0 ? $0 : nil },
            year: year,
            plot: J.str(d["plot"]),
            containerExtension: J.str(d["container_extension"])
        )
        item.streamURL = streamURL(kind: kind, id: rid, ext: item.containerExtension)
        return item
    }

    func detail(for item: MediaItem) async throws -> MediaDetail {
        switch item.kind {
        case .movie:
            let root = J.dict(try await call("get_vod_info", ["vod_id": item.remoteID])) ?? [:]
            let info = J.dict(root["info"]) ?? [:]
            let data = J.dict(root["movie_data"]) ?? [:]
            var it = item
            it.plot = J.str(info["plot"]) ?? J.str(info["description"]) ?? item.plot
            it.backdropURL = J.firstURL(info["backdrop_path"]) ?? item.backdropURL
            it.posterURL = item.posterURL ?? J.url(info["movie_image"]) ?? J.url(info["cover_big"])
            it.rating = item.rating ?? J.double(info["rating"]).flatMap { $0 > 0 ? $0 : nil }
            if let ext = J.str(data["container_extension"]) {
                it.containerExtension = ext
                it.streamURL = streamURL(kind: .movie, id: item.remoteID, ext: ext)
            }
            let release = J.str(info["releasedate"]) ?? J.str(info["release_date"])
            if it.year == nil { it.year = release.map { String($0.prefix(4)) } }
            return MediaDetail(item: it,
                               genres: J.str(info["genre"]),
                               cast: J.str(info["cast"]) ?? J.str(info["actors"]),
                               director: J.str(info["director"]),
                               releaseDate: release,
                               duration: J.str(info["duration"]),
                               trailer: J.str(info["youtube_trailer"]))

        case .series:
            let root = J.dict(try await call("get_series_info", ["series_id": item.remoteID])) ?? [:]
            let info = J.dict(root["info"]) ?? [:]
            var it = item
            it.plot = J.str(info["plot"]) ?? item.plot
            it.backdropURL = J.firstURL(info["backdrop_path"]) ?? item.backdropURL
            it.posterURL = item.posterURL ?? J.url(info["cover"])

            var raw: [[String: Any]] = []
            if let dict = root["episodes"] as? [String: Any] {
                for (_, value) in dict { raw += J.array(value) }
            } else if let arr = root["episodes"] as? [Any] {
                for value in arr {
                    if let d = value as? [String: Any] { raw.append(d) } else { raw += J.array(value) }
                }
            }
            var seasons: [Int: [Episode]] = [:]
            for e in raw {
                guard let eid = J.str(e["id"]) else { continue }
                let season = J.int(e["season"]) ?? 1
                let number = J.int(e["episode_num"]) ?? 0
                let einfo = J.dict(e["info"]) ?? [:]
                let ext = J.str(e["container_extension"]) ?? "mp4"
                seasons[season, default: []].append(Episode(
                    id: eid, season: season, number: number,
                    title: J.str(e["title"]) ?? "Episodio \(number)",
                    plot: J.str(einfo["plot"]),
                    stillURL: J.url(einfo["movie_image"]) ?? J.url(einfo["cover_big"]),
                    duration: J.str(einfo["duration"]),
                    containerExtension: ext,
                    streamURL: streamURL(kind: .episode, id: eid, ext: ext)))
            }
            for key in seasons.keys { seasons[key]?.sort { $0.number < $1.number } }
            return MediaDetail(item: it,
                               genres: J.str(info["genre"]),
                               cast: J.str(info["cast"]),
                               director: J.str(info["director"]),
                               releaseDate: J.str(info["releaseDate"]) ?? J.str(info["release_date"]),
                               trailer: J.str(info["youtube_trailer"]),
                               seasons: seasons)

        case .live, .episode:
            return MediaDetail(item: item)
        }
    }

    func search(_ query: String) async throws -> [MediaItem] {
        if searchIndex == nil {
            async let movies = try? fetchItems(kind: .movie, categoryID: nil)
            async let series = try? fetchItems(kind: .series, categoryID: nil)
            async let live = try? fetchItems(kind: .live, categoryID: nil)
            searchIndex = ((await movies) ?? []) + ((await series) ?? []) + ((await live) ?? [])
        }
        return (searchIndex ?? []).filter { $0.title.localizedStandardContains(query) }
    }

    // MARK: - URLs de reproducción

    /// También lo usa la sincronización para rehacer enlaces con la contraseña de este equipo.
    func streamURL(kind: MediaKind, id: String, ext: String?) -> URL? {
        let user = Self.pathEncode(config.username)
        let pass = Self.pathEncode(password)
        let root = base.absoluteString
        switch kind {
        case .live:
            let format = config.extra["liveFormat"] ?? "m3u8"
            return URL(string: "\(root)/live/\(user)/\(pass)/\(id).\(format)")
        case .movie:
            return URL(string: "\(root)/movie/\(user)/\(pass)/\(id).\(ext ?? "mp4")")
        case .episode:
            return URL(string: "\(root)/series/\(user)/\(pass)/\(id).\(ext ?? "mp4")")
        case .series:
            return nil
        }
    }

    private static func pathEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}
