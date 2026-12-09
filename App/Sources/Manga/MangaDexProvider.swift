import Foundation

/// MangaDex (api.mangadex.org). API pública, sin cuenta.
final class MangaDexProvider: MangaProvider {
    let id = "mangadex"
    let name = "MangaDex"

    private let api = URL(string: "https://api.mangadex.org")!
    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 25
        cfg.httpAdditionalHeaders = ["User-Agent": "JustWatch/0.3 (iOS)"]
        return URLSession(configuration: cfg)
    }()
    private let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private func get(_ path: String, _ query: [(String, String)] = []) async throws -> [String: Any] {
        guard var comps = URLComponents(url: api.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw SourceError.invalidURL
        }
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        guard let url = comps.url else { throw SourceError.invalidURL }
        let (data, response) = try await session.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SourceError.http(http.statusCode)
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw SourceError.badResponse }
        return obj
    }

    private func ratings(includeAdult: Bool, adultOnly: Bool = false) -> [String] {
        if adultOnly { return ["erotica", "pornographic"] }
        return includeAdult ? ["safe", "suggestive", "erotica", "pornographic"] : ["safe", "suggestive"]
    }

    private func baseQuery(offset: Int, languages: [String], ratings: [String]) -> [(String, String)] {
        var q: [(String, String)] = [("limit", "24"), ("offset", String(offset)),
                                     ("includes[]", "cover_art"), ("includes[]", "author")]
        q += languages.map { ("availableTranslatedLanguage[]", $0) }
        q += ratings.map { ("contentRating[]", $0) }
        return q
    }

    func list(_ list: MangaList, offset: Int, languages: [String], includeAdult: Bool) async throws -> [MangaSummary] {
        var q = baseQuery(offset: offset, languages: languages,
                          ratings: ratings(includeAdult: false, adultOnly: list == .adult))
        switch list {
        case .popular, .adult: q.append(("order[followedCount]", "desc"))
        case .latest: q.append(("order[latestUploadedChapter]", "desc"))
        case .topRated: q.append(("order[rating]", "desc"))
        case .newest: q.append(("order[createdAt]", "desc"))
        }
        if list == .adult && !includeAdult { return [] }
        return J.array(try await get("manga", q)["data"]).compactMap(parseManga)
    }

    func search(_ query: String, languages: [String], includeAdult: Bool) async throws -> [MangaSummary] {
        var q = baseQuery(offset: 0, languages: languages, ratings: ratings(includeAdult: includeAdult))
        q.append(("title", query))
        q.append(("order[relevance]", "desc"))
        return J.array(try await get("manga", q)["data"]).compactMap(parseManga)
    }

    func detail(_ manga: MangaSummary) async throws -> MangaSummary {
        let root = try await get("manga/\(manga.id)", [("includes[]", "cover_art"), ("includes[]", "author")])
        return J.dict(root["data"]).flatMap(parseManga) ?? manga
    }

    func chapters(for manga: MangaSummary, languages: [String]) async throws -> [MangaChapter] {
        var all: [MangaChapter] = []
        var offset = 0
        while true {
            var q: [(String, String)] = [("limit", "500"), ("offset", String(offset)),
                                         ("order[chapter]", "asc"), ("includes[]", "scanlation_group"),
                                         ("includeExternalUrl", "0")]
            q += languages.map { ("translatedLanguage[]", $0) }
            q += ratings(includeAdult: true).map { ("contentRating[]", $0) }
            let root = try await get("manga/\(manga.id)/feed", q)
            let data = J.array(root["data"])
            all += data.compactMap(parseChapter)
            offset += 500
            if data.isEmpty || offset >= (J.int(root["total"]) ?? 0) || offset >= 5000 { break }
        }
        // Un solo capítulo por número, el del idioma preferido.
        var best: [String: MangaChapter] = [:]
        for ch in all where ch.pageCount > 0 {
            let key = ch.number ?? ch.id
            if let current = best[key] {
                let a = languages.firstIndex(of: ch.language) ?? 99
                let b = languages.firstIndex(of: current.language) ?? 99
                if a < b { best[key] = ch }
            } else {
                best[key] = ch
            }
        }
        return best.values.sorted { $0.sortKey < $1.sortKey }
    }

    func pages(for chapter: MangaChapter, dataSaver: Bool) async throws -> [URL] {
        let root = try await get("at-home/server/\(chapter.id)")
        guard let base = J.str(root["baseUrl"]), let ch = J.dict(root["chapter"]), let hash = J.str(ch["hash"]) else {
            throw SourceError.badResponse
        }
        let files = (ch[dataSaver ? "dataSaver" : "data"] as? [String]) ?? []
        let folder = dataSaver ? "data-saver" : "data"
        return files.compactMap { URL(string: "\(base)/\(folder)/\(hash)/\($0)") }
    }

    // MARK: - Parseo

    private func pick(_ dict: [String: Any], _ prefer: [String]) -> String? {
        for key in prefer { if let s = J.str(dict[key]) { return s } }
        return nil
    }

    private func parseManga(_ d: [String: Any]) -> MangaSummary? {
        guard let id = J.str(d["id"]), let attr = J.dict(d["attributes"]) else { return nil }
        let titles = J.dict(attr["title"]) ?? [:]
        let title = pick(titles, ["en", "ja-ro", "es-la", "es"]) ?? titles.values.lazy.compactMap { J.str($0) }.first ?? "Sin título"
        let desc = J.dict(attr["description"]).flatMap { pick($0, ["es-la", "es", "en"]) }
        let tags = J.array(attr["tags"]).compactMap { t in
            J.dict(J.dict(t["attributes"])?["name"]).flatMap { pick($0, ["en"]) }
        }
        var cover: URL?
        var author: String?
        for rel in J.array(d["relationships"]) {
            let type = J.str(rel["type"])
            let rattr = J.dict(rel["attributes"])
            if type == "cover_art", let file = J.str(rattr?["fileName"]) {
                cover = URL(string: "https://uploads.mangadex.org/covers/\(id)/\(file).\(DataSaver.active ? 256 : 512).jpg")
            } else if type == "author", author == nil {
                author = J.str(rattr?["name"])
            }
        }
        return MangaSummary(id: id, provider: self.id, title: title, coverURL: cover, description: desc,
                            status: J.str(attr["status"]), year: J.int(attr["year"]),
                            contentRating: J.str(attr["contentRating"]), tags: tags, author: author)
    }

    private func parseChapter(_ d: [String: Any]) -> MangaChapter? {
        guard let id = J.str(d["id"]), let attr = J.dict(d["attributes"]) else { return nil }
        if J.str(attr["externalUrl"]) != nil { return nil }
        let group = J.array(d["relationships"]).first { J.str($0["type"]) == "scanlation_group" }
            .flatMap { J.str(J.dict($0["attributes"])?["name"]) }
        return MangaChapter(id: id,
                            number: J.str(attr["chapter"]),
                            volume: J.str(attr["volume"]),
                            title: J.str(attr["title"]),
                            language: J.str(attr["translatedLanguage"]) ?? "?",
                            group: group,
                            publishedAt: J.str(attr["publishAt"]).flatMap { isoFormatter.date(from: $0) },
                            pageCount: J.int(attr["pages"]) ?? 0)
    }
}
