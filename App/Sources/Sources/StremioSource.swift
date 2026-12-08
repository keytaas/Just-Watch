import Foundation

/// Una forma de reproducir algo que se elige al pulsar «Reproducir» (p. ej. streams de Stremio).
struct StreamOption: Identifiable, Hashable {
    var id: String { url.absoluteString + title }
    let title: String
    let url: URL
    var headers: [String: String] = [:]
}

/// Add-on de Stremio: catálogos, ficha (meta) y streams.
/// Los vídeos usan `stremio://tipo/id` como URL provisional; al reproducir se piden los streams
/// a todos los add-ons de Stremio añadidos que los ofrezcan.
final class StremioSource: MediaSource {
    let config: SourceConfig
    private let base: URL
    private var manifest: [String: Any]?
    private static let cinemeta = URL(string: "https://v3-cinemeta.strem.io")!

    init(config: SourceConfig) throws {
        var raw = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("stremio://") { raw = "https://" + raw.dropFirst("stremio://".count) }
        if !raw.lowercased().hasPrefix("http") { raw = "https://" + raw }
        if raw.hasSuffix("/manifest.json") { raw = String(raw.dropLast("/manifest.json".count)) }
        while raw.hasSuffix("/") { raw.removeLast() }
        guard let url = URL(string: raw) else { throw SourceError.invalidURL }
        self.config = config
        self.base = url
    }

    private func get(_ url: URL) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw SourceError.http(http.statusCode) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SourceError.badResponse }
        return json
    }

    private func resource(_ base: URL, _ parts: String...) -> URL {
        let path = parts.map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? $0 }.joined(separator: "/")
        return URL(string: base.absoluteString + "/" + path + ".json")!
    }

    private func loadManifest() async throws -> [String: Any] {
        if let manifest { return manifest }
        let m = try await get(base.appendingPathComponent("manifest.json"))
        manifest = m
        return m
    }

    /// Si el add-on ofrece un recurso ("stream", "meta"…) para ese tipo e id.
    private func offers(_ name: String, type: String, id: String) async -> Bool {
        guard let m = try? await loadManifest() else { return false }
        let types = (m["types"] as? [String]) ?? []
        let prefixes = m["idPrefixes"] as? [String]
        for r in (m["resources"] as? [Any]) ?? [] {
            if let s = r as? String, s == name {
                return types.contains(type) && (prefixes.map { p in p.contains { id.hasPrefix($0) } } ?? true)
            }
            if let d = r as? [String: Any], d["name"] as? String == name {
                let t = (d["types"] as? [String]) ?? types
                let p = (d["idPrefixes"] as? [String]) ?? prefixes
                return t.contains(type) && (p.map { pp in pp.contains { id.hasPrefix($0) } } ?? true)
            }
        }
        return false
    }

    private static func kind(for type: String) -> MediaKind? {
        switch type {
        case "movie": .movie
        case "series", "anime": .series
        case "tv", "channel": .live
        default: nil
        }
    }

    private func item(_ meta: [String: Any], type: String, category: String?) -> MediaItem? {
        guard let id = J.str(meta["id"]), let name = J.str(meta["name"]) else { return nil }
        let t = J.str(meta["type"]) ?? type
        guard let kind = Self.kind(for: t) else { return nil }
        return MediaItem(id: "\(config.id.uuidString):stremio:\(t):\(id)", sourceID: config.id, remoteID: "\(t)|\(id)",
                         kind: kind, title: name, posterURL: J.url(meta["poster"]), backdropURL: J.url(meta["background"]),
                         categoryID: category, rating: J.double(meta["imdbRating"]), year: J.str(meta["releaseInfo"]),
                         plot: J.str(meta["description"]),
                         streamURL: kind == .series ? nil : URL(string: "stremio://\(t)/\(id)"))
    }

    // MARK: MediaSource

    func validate() async throws -> AccountInfo? {
        let m = try await loadManifest()
        guard m["id"] != nil else { throw SourceError.badResponse }
        return AccountInfo(status: J.str(m["name"]))
    }

    func categories(kind: MediaKind) async throws -> [MediaCategory] {
        let m = try await loadManifest()
        let addon = J.str(m["name"]) ?? config.name
        return J.array(m["catalogs"]).compactMap { c in
            guard let type = J.str(c["type"]), let id = J.str(c["id"]), Self.kind(for: type) == kind else { return nil }
            // Catálogos que exigen un filtro (p. ej. solo búsqueda) no se listan.
            let required = J.array(c["extra"]).contains { ($0["isRequired"] as? Bool) == true }
            if required || (c["extraRequired"] as? [Any])?.isEmpty == false { return nil }
            let name = J.str(c["name"]) ?? id
            return MediaCategory(sourceID: config.id, remoteID: "\(type)|\(id)", kind: kind, name: "\(name) · \(addon)")
        }
    }

    func items(in category: MediaCategory) async throws -> [MediaItem] {
        let parts = category.remoteID.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return [] }
        var out: [MediaItem] = []
        for skip in [0, 100] {
            let url = skip == 0 ? resource(base, "catalog", parts[0], parts[1])
                                : URL(string: base.absoluteString + "/catalog/\(parts[0])/\(parts[1])/skip=\(skip).json")!
            guard let json = try? await get(url) else { break }
            let metas = J.array(json["metas"])
            out += metas.compactMap { item($0, type: parts[0], category: category.remoteID) }
            if metas.count < 50 { break }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.id).inserted }
    }

    func detail(for item: MediaItem) async throws -> MediaDetail {
        let parts = item.remoteID.split(separator: "|", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return MediaDetail(item: item) }
        let (type, id) = (parts[0], parts[1])
        var json: [String: Any]?
        if await offers("meta", type: type, id: id) { json = try? await get(resource(base, "meta", type, id)) }
        if json == nil, id.hasPrefix("tt") { json = try? await get(resource(Self.cinemeta, "meta", type, id)) }
        guard let meta = J.dict(json?["meta"]) else { return MediaDetail(item: item) }
        var it = item
        it.plot = J.str(meta["description"]) ?? it.plot
        it.posterURL = J.url(meta["poster"]) ?? it.posterURL
        it.backdropURL = J.url(meta["background"]) ?? it.backdropURL
        it.year = J.str(meta["releaseInfo"]) ?? it.year
        var seasons: [Int: [Episode]] = [:]
        for v in J.array(meta["videos"]) {
            guard let vid = J.str(v["id"]) else { continue }
            let s = J.int(v["season"]) ?? 1
            let e = J.int(v["episode"]) ?? J.int(v["number"]) ?? (seasons[s]?.count ?? 0) + 1
            seasons[s, default: []].append(Episode(id: vid, season: s, number: e,
                                                   title: J.str(v["title"]) ?? J.str(v["name"]) ?? "Episodio \(e)",
                                                   plot: J.str(v["overview"]), stillURL: J.url(v["thumbnail"]),
                                                   streamURL: URL(string: "stremio://\(type)/\(vid)")))
        }
        for k in seasons.keys { seasons[k]?.sort { $0.number < $1.number } }
        if (type == "tv" || type == "channel" || type == "movie"), seasons.count == 1, let only = seasons.values.first, only.count == 1 { seasons = [:] }
        let genres = (meta["genres"] as? [String])?.joined(separator: ", ")
        let cast = (meta["cast"] as? [String])?.prefix(6).joined(separator: ", ")
        let director = (meta["director"] as? [String])?.joined(separator: ", ")
        return MediaDetail(item: it, genres: genres, cast: cast, director: director,
                           releaseDate: J.str(meta["released"]).map { String($0.prefix(10)) }, duration: J.str(meta["runtime"]),
                           seasons: seasons)
    }

    func search(_ query: String) async throws -> [MediaItem] {
        let m = try await loadManifest()
        var out: [MediaItem] = []
        for c in J.array(m["catalogs"]) {
            guard let type = J.str(c["type"]), let id = J.str(c["id"]), Self.kind(for: type) != nil,
                  J.array(c["extra"]).contains(where: { J.str($0["name"]) == "search" }) || (c["extraSupported"] as? [String])?.contains("search") == true
            else { continue }
            let q = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
            guard let url = URL(string: base.absoluteString + "/catalog/\(type)/\(id)/search=\(q).json"),
                  let json = try? await get(url) else { continue }
            out += J.array(json["metas"]).compactMap { item($0, type: type, category: nil) }
        }
        return out
    }

    /// Streams reproducibles (con URL directa) de este add-on para `stremio://tipo/id`.
    func streams(type: String, id: String) async -> [StreamOption] {
        guard await offers("stream", type: type, id: id),
              let json = try? await get(resource(base, "stream", type, id)) else { return [] }
        let addon = J.str(manifest?["name"]) ?? config.name
        return J.array(json["streams"]).compactMap { s in
            guard let u = J.url(s["url"]) else { return nil }
            let label = [J.str(s["name"]), J.str(s["title"]) ?? J.str(s["description"])]
                .compactMap { $0?.replacingOccurrences(of: "\n", with: " · ") }.joined(separator: " — ")
            let headers = (J.dict(J.dict(J.dict(s["behaviorHints"])?["proxyHeaders"])?["request"]) as? [String: String]) ?? [:]
            return StreamOption(title: label.isEmpty ? addon : "\(addon): \(label)", url: u, headers: headers)
        }
    }
}
