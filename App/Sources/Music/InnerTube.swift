import Foundation
import CryptoKit

/// Minimal client for the YouTube Music web API (the same one music.youtube.com uses).
actor InnerTube {
    static let shared = InnerTube()

    private let base = URL(string: "https://music.youtube.com/youtubei/v1/")!
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        return URLSession(configuration: config)
    }()
    private var visitorData: String?
    /// Cookies de la cuenta de YouTube Music (si el usuario inició sesión).
    private var cookies: String?

    func setCookies(_ value: String?) {
        cookies = (value?.isEmpty == false) ? value : nil
        visitorData = nil
    }

    var isLoggedIn: Bool { sapisid != nil }

    private var sapisid: String? {
        guard let cookies else { return nil }
        var found: [String: String] = [:]
        for part in cookies.split(separator: ";") {
            let kv = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if kv.count == 2 { found[kv[0]] = kv[1] }
        }
        return found["SAPISID"] ?? found["__Secure-3PAPISID"]
    }

    private func authHeader() -> String? {
        guard let sapisid else { return nil }
        let ts = Int(Date().timeIntervalSince1970)
        let digest = Insecure.SHA1.hash(data: Data("\(ts) \(sapisid) https://music.youtube.com".utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return "SAPISIDHASH \(ts)_\(hex)"
    }

    enum Failure: LocalizedError {
        case http(Int), badResponse
        var errorDescription: String? {
            switch self {
            case .http(let code): return "YouTube Music respondió con error \(code)"
            case .badResponse: return "Respuesta inesperada de YouTube Music"
            }
        }
    }

    private var clientVersion: String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd"
        f.timeZone = TimeZone(identifier: "UTC")
        return "1." + f.string(from: Date().addingTimeInterval(-86_400 * 2)) + ".01.00"
    }

    private func context() -> [String: Any] {
        var client: [String: Any] = [
            "clientName": "WEB_REMIX",
            "clientVersion": clientVersion,
            "hl": Locale.current.language.languageCode?.identifier ?? "es",
            "gl": Locale.current.region?.identifier ?? "US",
        ]
        if let visitorData { client["visitorData"] = visitorData }
        return ["client": client, "user": [String: Any]()]
    }

    private func call(_ endpoint: String, _ body: [String: Any], query: [URLQueryItem] = []) async throws -> [String: Any] {
        var request = URLRequest(url: base.appendingPathComponent(endpoint).appending(queryItems: [URLQueryItem(name: "prettyPrint", value: "false")] + query))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://music.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        if let visitorData { request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id") }
        if let cookies, let auth = authHeader() {
            request.setValue(cookies, forHTTPHeaderField: "Cookie")
            request.setValue(auth, forHTTPHeaderField: "Authorization")
            request.setValue("https://music.youtube.com", forHTTPHeaderField: "X-Origin")
            request.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
        }
        var payload = body
        payload["context"] = context()
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw Failure.http(http.statusCode)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.badResponse }
        if visitorData == nil, let v = YTJSON.str(json, "responseContext", "visitorData") { visitorData = v }
        return json
    }

    // MARK: - Public API

    func search(_ query: String) async throws -> [OnlineSong] {
        // "Songs" filter, as used by music.youtube.com.
        let json = try await call("search", ["query": query, "params": "EgWKAQIIAWoMEA4QChADEAQQCRAF"])
        var songs = Parser.songs(in: json)
        if songs.isEmpty {
            songs = Parser.songs(in: try await call("search", ["query": query]))
        }
        return songs.uniqued()
    }

    /// Búsqueda en YouTube normal (vídeos largos, directos, versiones que no están en YouTube Music).
    func searchYouTube(_ query: String) async throws -> [OnlineSong] {
        var request = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/search?prettyPrint=false")!)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        request.setValue("https://www.youtube.com/", forHTTPHeaderField: "Referer")
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        let client: [String: Any] = ["clientName": "WEB", "clientVersion": "2.20251201.00.00",
                                     "hl": Locale.current.language.languageCode?.identifier ?? "es", "gl": Locale.current.region?.identifier ?? "US"]
        request.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "params": "EgIQAQ%3D%3D", "context": ["client": client]])
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { throw Failure.http(http.statusCode) }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.badResponse }
        var out: [OnlineSong] = []
        func text(_ o: Any?) -> String {
            guard let d = o as? [String: Any] else { return "" }
            if let runs = d["runs"] as? [[String: Any]] { return runs.compactMap { $0["text"] as? String }.joined() }
            return d["simpleText"] as? String ?? ""
        }
        YTJSON.walk(json) { key, value in
            guard key == "videoRenderer", let v = value as? [String: Any], let id = v["videoId"] as? String,
                  !out.contains(where: { $0.videoID == id }) else { return }
            let len = text(v["lengthText"])
            let parts = len.split(separator: ":").compactMap { Double($0) }
            let secs = parts.reduce(0) { $0 * 60 + $1 }
            out.append(OnlineSong(videoID: id, title: text(v["title"]), artist: text(v["ownerText"] ?? v["longBylineText"]),
                                  album: nil, duration: secs > 0 ? secs : nil,
                                  thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(id)/mqdefault.jpg")))
        }
        return out
    }

    func suggestions(_ query: String) async throws -> [String] {
        let json = try await call("music/get_search_suggestions", ["input": query])
        var out: [String] = []
        YTJSON.walk(json) { key, value in
            if key == "searchSuggestionRenderer", let dict = value as? [String: Any],
               let runs = YTJSON.arr(dict, "suggestion", "runs") {
                out.append(runs.compactMap { ($0 as? [String: Any])?["text"] as? String }.joined())
            }
        }
        return Array(out.prefix(8))
    }

    /// The "up next" radio for a song, or the full queue for a playlist / album.
    func watchQueue(videoID: String? = nil, playlistID: String? = nil) async throws -> [OnlineSong] {
        var body: [String: Any] = ["enablePersistentPlaylistPanel": true, "isAudioOnly": true, "tunerSettingValue": "AUTOMIX_SETTING_NORMAL"]
        if let videoID {
            body["videoId"] = videoID
            body["playlistId"] = playlistID ?? "RDAMVM" + videoID
            body["params"] = "wAEB"
        } else if let playlistID {
            body["playlistId"] = playlistID.hasPrefix("VL") ? String(playlistID.dropFirst(2)) : playlistID
        }
        let json = try await call("next", body)
        return Parser.panelSongs(in: json).uniqued()
    }

    func home() async throws -> [HomeShelf] { try await homePage().shelves }

    /// Inicio con sus filtros de arriba («Relajarse», «Entrenar»…) y varias páginas más (como al bajar en YouTube Music).
    func homePage(params: String? = nil, pages: Int = 4) async throws -> (shelves: [HomeShelf], chips: [HomeChip]) {
        var body: [String: Any] = ["browseId": "FEmusic_home"]
        if let params { body["params"] = params }
        let json = try await call("browse", body)
        var shelves = Parser.shelves(in: json)
        var chips: [HomeChip] = []
        YTJSON.walk(json) { key, value in
            guard key == "chipCloudChipRenderer", let d = value as? [String: Any], let t = Parser.text(d["text"]),
                  let p = YTJSON.str(d, "navigationEndpoint", "browseEndpoint", "params") else { return }
            chips.append(HomeChip(title: t, params: p))
        }
        var token = Parser.continuation(in: json)
        var n = 0
        while let t = token, n < pages {
            n += 1
            guard let more = try? await call("browse", [:], query: [URLQueryItem(name: "ctoken", value: t), URLQueryItem(name: "continuation", value: t),
                                                                   URLQueryItem(name: "type", value: "next")]) else { break }
            let next = Parser.shelves(in: more)
            if next.isEmpty { break }
            shelves += next
            token = Parser.continuation(in: more)
        }
        var seen = Set<String>()
        return (shelves.filter { seen.insert($0.title).inserted }, chips)
    }

    /// «Géneros y estados de ánimo» de YouTube Music.
    func moods() async throws -> [MoodTile] {
        let json = try await call("browse", ["browseId": "FEmusic_moods_and_genres"])
        var out: [MoodTile] = []
        YTJSON.walk(json) { key, value in
            guard key == "musicNavigationButtonRenderer", let d = value as? [String: Any], let t = Parser.text(d["buttonText"]),
                  let p = YTJSON.str(d, "clickCommand", "browseEndpoint", "params") else { return }
            let argb = (YTJSON.nav(d, ["solid", "leftStripeColor"]) as? NSNumber)?.uint32Value ?? 0xFF7A5CFF
            out.append(MoodTile(title: t, params: p, color: argb))
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.params).inserted }
    }

    /// Listas de un género o estado de ánimo.
    func mood(_ params: String) async throws -> [HomeShelf] {
        let json = try await call("browse", ["browseId": "FEmusic_moods_and_genres_category", "params": params])
        var shelves = Parser.shelves(in: json)
        if shelves.isEmpty {   // a veces viene como cuadrícula
            var items: [HomeItem] = []
            YTJSON.walk(json) { key, value in
                guard key == "musicTwoRowItemRenderer", let d = value as? [String: Any], let i = Parser.twoRow(d) else { return }
                items.append(i)
            }
            if !items.isEmpty { shelves = [HomeShelf(title: "Listas", items: items)] }
        }
        return shelves
    }

    /// Radio de un artista (o, si no tiene, sus canciones).
    func artistRadio(_ browseID: String) async throws -> String? {
        let json = try await call("browse", ["browseId": browseID])
        var radio: String?
        YTJSON.walk(json) { key, value in
            guard radio == nil, key == "watchPlaylistEndpoint", let d = value as? [String: Any],
                  let p = d["playlistId"] as? String, p.hasPrefix("RD") else { return }
            radio = p
        }
        if radio == nil {
            YTJSON.walk(json) { key, value in
                guard radio == nil, key == "watchPlaylistEndpoint", let d = value as? [String: Any], let p = d["playlistId"] as? String else { return }
                radio = p
            }
        }
        return radio
    }

    // MARK: - Cuenta (requiere sesión)

    struct Account: Hashable { let name: String; let handle: String?; let photo: URL? }

    func account() async throws -> Account? {
        let json = try await call("account/account_menu", [:])
        var result: Account?
        YTJSON.walk(json) { key, value in
            guard result == nil, key == "activeAccountHeaderRenderer", let d = value as? [String: Any] else { return }
            result = Account(name: Parser.text(d["accountName"]) ?? "Cuenta",
                             handle: Parser.text(d["channelHandle"]),
                             photo: Parser.bestThumbnail(d["accountPhoto"]))
        }
        return result
    }

    /// Canciones con «Me gusta».
    func likedSongs() async throws -> [OnlineSong] {
        Parser.songs(in: try await call("browse", ["browseId": "VLLM"])).uniqued()
    }

    /// Historial de escucha de la cuenta.
    func history() async throws -> [OnlineSong] {
        Parser.songs(in: try await call("browse", ["browseId": "FEmusic_history"]))
    }

    /// Listas guardadas o creadas por el usuario.
    func libraryPlaylists() async throws -> [OnlineCollection] {
        let json = try await call("browse", ["browseId": "FEmusic_liked_playlists"])
        var out: [OnlineCollection] = []
        YTJSON.walk(json) { key, value in
            guard key == "musicTwoRowItemRenderer", let d = value as? [String: Any] else { return }
            guard let title = Parser.text(d["title"]),
                  let browseID = YTJSON.str(d, "navigationEndpoint", "browseEndpoint", "browseId"),
                  browseID.hasPrefix("VL") else { return }
            let subtitle = Parser.runs(d["subtitle"]).compactMap { $0["text"] as? String }.joined()
            out.append(OnlineCollection(title: title, subtitle: subtitle, thumbnailURL: Parser.bestThumbnail(d), playlistID: browseID))
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.playlistID).inserted }
    }

    /// Canciones de una lista (para verla antes de reproducir).
    func playlistSongs(_ playlistID: String) async throws -> [OnlineSong] {
        let id = playlistID.hasPrefix("VL") ? playlistID : "VL" + playlistID
        return Parser.songs(in: try await call("browse", ["browseId": id])).uniqued()
    }

    /// Añade una canción a una lista de la cuenta (sin duplicar).
    func addToPlaylist(_ videoID: String, playlistID: String) async throws {
        let id = playlistID.hasPrefix("VL") ? String(playlistID.dropFirst(2)) : playlistID
        let json = try await call("browse/edit_playlist", [
            "playlistId": id,
            "actions": [["action": "ACTION_ADD_VIDEO", "addedVideoId": videoID, "dedupeOption": "DEDUPE_OPTION_SKIP"]],
        ])
        if let status = json["status"] as? String, status != "STATUS_SUCCEEDED" { throw Failure.badResponse }
    }

    /// Me gusta / quitar me gusta en la cuenta.
    func rate(_ videoID: String, like: Bool) async throws {
        _ = try await call(like ? "like/like" : "like/removelike", ["target": ["videoId": videoID]])
    }

    /// Apunta la canción en el historial de YouTube Music (como hace la web al reproducir).
    func recordPlay(_ videoID: String) async {
        guard isLoggedIn,
              let json = try? await call("player", ["videoId": videoID]),
              let base = YTJSON.str(json, "playbackTracking", "videostatsPlaybackUrl", "baseUrl"),
              var comps = URLComponents(string: base) else { return }
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        let cpn = String((0..<16).map { _ in chars.randomElement()! })
        comps.queryItems = (comps.queryItems ?? []) + [URLQueryItem(name: "ver", value: "2"), URLQueryItem(name: "c", value: "WEB_REMIX"), URLQueryItem(name: "cpn", value: cpn)]
        guard let url = comps.url else { return }
        var request = URLRequest(url: url)
        if let cookies { request.setValue(cookies, forHTTPHeaderField: "Cookie") }
        if let auth = authHeader() { request.setValue(auth, forHTTPHeaderField: "Authorization") }
        request.setValue("https://music.youtube.com", forHTTPHeaderField: "X-Origin")
        _ = try? await session.data(for: request)
    }
}

// MARK: - JSON helpers

enum YTJSON {
    static func nav(_ obj: Any?, _ path: [Any]) -> Any? {
        var cur = obj
        for p in path {
            if let k = p as? String { cur = (cur as? [String: Any])?[k] }
            else if let i = p as? Int {
                guard let a = cur as? [Any] else { return nil }
                let idx = i < 0 ? a.count + i : i
                guard a.indices.contains(idx) else { return nil }
                cur = a[idx]
            }
            if cur == nil { return nil }
        }
        return cur
    }
    static func str(_ obj: Any?, _ path: Any...) -> String? { nav(obj, path) as? String }
    static func arr(_ obj: Any?, _ path: Any...) -> [Any]? { nav(obj, path) as? [Any] }
    static func dict(_ obj: Any?, _ path: Any...) -> [String: Any]? { nav(obj, path) as? [String: Any] }

    /// Depth-first walk over every key/value pair.
    static func walk(_ obj: Any, _ visit: (String, Any) -> Void) {
        if let d = obj as? [String: Any] {
            for (k, v) in d { visit(k, v); walk(v, visit) }
        } else if let a = obj as? [Any] {
            for v in a { walk(v, visit) }
        }
    }
}

// MARK: - Parsing

enum Parser {
    static func runs(_ obj: Any?) -> [[String: Any]] {
        (YTJSON.nav(obj, ["runs"]) as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
    }

    static func text(_ obj: Any?) -> String? {
        let r = runs(obj).compactMap { $0["text"] as? String }.joined()
        return r.isEmpty ? (YTJSON.str(obj, "simpleText")) : r
    }

    static func bestThumbnail(_ obj: Any?) -> URL? {
        var found: [Any]?
        if let t = YTJSON.arr(obj, "thumbnail", "musicThumbnailRenderer", "thumbnail", "thumbnails") { found = t }
        else if let t = YTJSON.arr(obj, "thumbnailRenderer", "musicThumbnailRenderer", "thumbnail", "thumbnails") { found = t }
        else if let t = YTJSON.arr(obj, "thumbnail", "thumbnails") { found = t }
        else if let t = YTJSON.arr(obj, "thumbnail", "croppedSquareThumbnailRenderer", "thumbnail", "thumbnails") { found = t }
        guard var s = (found?.last as? [String: Any])?["url"] as? String else { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        // Ask Google's image server for a bigger square image.
        if let r = s.range(of: #"=w\d+-h\d+"#, options: .regularExpression) {
            s.replaceSubrange(r, with: DataSaver.active ? "=w226-h226" : "=w544-h544")   // ahorro de datos: más pequeña
        }
        return URL(string: s)
    }

    static func seconds(_ s: String) -> Double? {
        let parts = s.split(separator: ":").compactMap { Double($0) }
        guard (2...3).contains(parts.count) else { return nil }
        return parts.reduce(0) { $0 * 60 + $1 }
    }

    static func pageType(_ run: [String: Any]) -> String? {
        YTJSON.str(run, "navigationEndpoint", "browseEndpoint", "browseEndpointContextSupportedConfigs", "browseEndpointContextMusicConfig", "pageType")
    }

    /// Splits "Artist • Album • 3:45" style runs into fields.
    static func byline(_ r: [[String: Any]]) -> (artist: String, album: String?, duration: Double?) {
        var artists: [String] = []
        var album: String?
        var duration: Double?
        var plain: [String] = []
        for run in r {
            guard let t = run["text"] as? String else { continue }
            let trimmed = t.trimmingCharacters(in: .whitespaces)
            if trimmed == "•" || trimmed == "&" || trimmed == "," || trimmed.isEmpty { continue }
            switch pageType(run) {
            case "MUSIC_PAGE_TYPE_ARTIST", "MUSIC_PAGE_TYPE_USER_CHANNEL": artists.append(trimmed)
            case "MUSIC_PAGE_TYPE_ALBUM": album = trimmed
            default:
                if let d = seconds(trimmed) { duration = d } else { plain.append(trimmed) }
            }
        }
        if artists.isEmpty {
            // Skip type labels such as "Canción" / "Song" when there are more fields.
            let candidates = plain.count > 1 ? Array(plain.dropFirst()) : plain
            if let first = candidates.first(where: { !$0.contains("reproducciones") && !$0.contains("views") && Int($0) == nil }) {
                artists = [first]
            }
        }
        return (artists.isEmpty ? "Artista desconocido" : artists.joined(separator: ", "), album, duration)
    }

    static func song(fromListItem item: [String: Any]) -> OnlineSong? {
        let videoID = YTJSON.str(item, "playlistItemData", "videoId")
            ?? YTJSON.str(item, "overlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer", "playNavigationEndpoint", "watchEndpoint", "videoId")
            ?? YTJSON.str(item, "flexColumns", 0, "musicResponsiveListItemFlexColumnRenderer", "text", "runs", 0, "navigationEndpoint", "watchEndpoint", "videoId")
        guard let videoID,
              let title = text(YTJSON.nav(item, ["flexColumns", 0, "musicResponsiveListItemFlexColumnRenderer", "text"])) else { return nil }
        var r: [[String: Any]] = []
        if let cols = YTJSON.arr(item, "flexColumns") {
            for col in cols.dropFirst() {
                let colRuns = runs(YTJSON.nav(col, ["musicResponsiveListItemFlexColumnRenderer", "text"]))
                if !r.isEmpty && !colRuns.isEmpty { r.append(["text": " • "]) }
                r += colRuns
            }
        }
        var info = byline(r)
        if info.duration == nil, let fixed = text(YTJSON.nav(item, ["fixedColumns", 0, "musicResponsiveListItemFixedColumnRenderer", "text"])) {
            info.duration = seconds(fixed)
        }
        return OnlineSong(videoID: videoID, title: title, artist: info.artist, album: info.album,
                          duration: info.duration, thumbnailURL: bestThumbnail(item))
    }

    static func song(fromPanel item: [String: Any]) -> OnlineSong? {
        guard item["unplayableText"] == nil,
              let videoID = item["videoId"] as? String,
              let title = text(item["title"]) else { return nil }
        let info = byline(runs(item["longBylineText"]))
        let duration = text(item["lengthText"]).flatMap(seconds)
        return OnlineSong(videoID: videoID, title: title, artist: info.artist, album: info.album,
                          duration: duration ?? info.duration, thumbnailURL: bestThumbnail(item))
    }

    static func songs(in json: [String: Any]) -> [OnlineSong] {
        var out: [OnlineSong] = []
        YTJSON.walk(json) { key, value in
            if key == "musicResponsiveListItemRenderer", let d = value as? [String: Any], let s = song(fromListItem: d) {
                out.append(s)
            }
        }
        return out
    }

    static func panelSongs(in json: [String: Any]) -> [OnlineSong] {
        var out: [OnlineSong] = []
        YTJSON.walk(json) { key, value in
            if key == "playlistPanelVideoRenderer", let d = value as? [String: Any], let s = song(fromPanel: d) {
                out.append(s)
            }
        }
        return out
    }

    static func shelves(in json: [String: Any]) -> [HomeShelf] {
        var shelves: [HomeShelf] = []
        YTJSON.walk(json) { key, value in
            guard key == "musicCarouselShelfRenderer", let shelf = value as? [String: Any] else { return }
            let title = text(YTJSON.nav(shelf, ["header", "musicCarouselShelfBasicHeaderRenderer", "title"])) ?? ""
            var items: [HomeItem] = []
            for entry in (shelf["contents"] as? [Any]) ?? [] {
                if let li = YTJSON.dict(entry, "musicResponsiveListItemRenderer"), let s = song(fromListItem: li) {
                    items.append(.song(s))
                } else if let two = YTJSON.dict(entry, "musicTwoRowItemRenderer"), let item = twoRow(two) {
                    items.append(item)
                }
            }
            if !items.isEmpty, !title.isEmpty { shelves.append(HomeShelf(title: title, items: items)) }
        }
        return shelves
    }

    static func continuation(in json: [String: Any]) -> String? {
        var token: String?
        YTJSON.walk(json) { key, value in
            guard token == nil, key == "nextContinuationData", let d = value as? [String: Any] else { return }
            token = d["continuation"] as? String
        }
        return token
    }

    static func twoRow(_ d: [String: Any]) -> HomeItem? {
        guard let title = text(d["title"]) else { return nil }
        let subtitleRuns = runs(d["subtitle"])
        let subtitle = subtitleRuns.compactMap { $0["text"] as? String }.joined()
        let thumb = bestThumbnail(d)
        let wide = (d["aspectRatio"] as? String)?.contains("16_9") == true
        if let videoID = YTJSON.str(d, "navigationEndpoint", "watchEndpoint", "videoId") {
            let info = byline(subtitleRuns)
            let song = OnlineSong(videoID: videoID, title: title, artist: info.artist, album: info.album, duration: nil, thumbnailURL: thumb)
            return wide ? .video(song) : .song(song)
        }
        let pageType = YTJSON.str(d, "navigationEndpoint", "browseEndpoint", "browseEndpointContextSupportedConfigs", "browseEndpointContextMusicConfig", "pageType")
        if pageType == "MUSIC_PAGE_TYPE_ARTIST", let id = YTJSON.str(d, "navigationEndpoint", "browseEndpoint", "browseId") {
            return .artist(OnlineArtist(id: id, name: title, subtitle: subtitle, thumbnailURL: thumb))
        }
        let overlay = YTJSON.nav(d, ["thumbnailOverlay", "musicItemThumbnailOverlayRenderer", "content", "musicPlayButtonRenderer", "playNavigationEndpoint"])
        let playlistID = YTJSON.str(overlay, "watchPlaylistEndpoint", "playlistId")
            ?? YTJSON.str(overlay, "watchEndpoint", "playlistId")
        guard let playlistID else { return nil }
        let c = OnlineCollection(title: title, subtitle: subtitle, thumbnailURL: thumb, playlistID: playlistID)
        return pageType == "MUSIC_PAGE_TYPE_ALBUM" ? .album(c) : .collection(c)
    }
}

extension Array where Element == OnlineSong {
    func uniqued() -> [OnlineSong] {
        var seen = Set<String>()
        return filter { seen.insert($0.videoID).inserted }
    }
}
