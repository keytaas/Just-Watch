import Foundation
import UIKit

/// Servidor Jellyfin: bibliotecas (películas, series, vídeos) y listas de reproducción
/// (p. ej. la lista que alimenta MeTube). Se reproduce por HLS para que iOS lo abra todo.
final class JellyfinSource: MediaSource {
    let config: SourceConfig
    private let base: URL
    private let password: String
    private var token: String?
    private var userID: String?
    private var cache: [String: [MediaItem]] = [:]
    /// Tipo de cada elemento (Audio, Video, Movie…) para saber cómo reproducirlo.
    private(set) var itemTypes: [String: String] = [:]

    private static var deviceID: String {
        if let d = UserDefaults.standard.string(forKey: "jellyfin.deviceID") { return d }
        let d = UUID().uuidString
        UserDefaults.standard.set(d, forKey: "jellyfin.deviceID")
        return d
    }

    init(config: SourceConfig, password: String) throws {
        var raw = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.lowercased().hasPrefix("http") { raw = "http://" + raw }
        while raw.hasSuffix("/") { raw.removeLast() }
        guard let url = URL(string: raw) else { throw SourceError.invalidURL }
        self.config = config
        self.base = url
        self.password = password
    }

    private var authHeader: String {
        var h = #"MediaBrowser Client="Just-Play", Device="\#(UIDevice.current.name)", DeviceId="\#(Self.deviceID)", Version="1.0""#
        if let token { h += #", Token="\#(token)""# }
        return h
    }

    private func request(_ path: String, _ query: [String: String] = [:], method: String = "GET", body: [String: Any]? = nil) async throws -> Any {
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.timeoutInterval = 30
        // Jellyfin nuevo (10.11+) solo lee la cabecera Authorization: X-Emby-Authorization, X-Emby-Token y
        // `api_key` son la forma antigua y, si no, responde 400 al iniciar sesión. La sesión va dentro (Token="…").
        req.setValue(authHeader, forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse {
            if let d = http.value(forHTTPHeaderField: "Date"), let date = Self.httpDate.date(from: d) { serverDate = date }
            if http.statusCode == 401 { throw SourceError.unauthorized }
            if !(200..<300).contains(http.statusCode) { throw SourceError.http(http.statusCode) }
        }
        if data.isEmpty { return [:] as [String: Any] }
        return try JSONSerialization.jsonObject(with: data)
    }

    /// Inicia sesión con usuario y contraseña, o usa la contraseña como clave de API si no hay usuario.
    private func login() async throws {
        if token != nil, userID != nil { return }
        if config.username.isEmpty {
            token = password
            let users = (try await request("Users") as? [Any]) ?? []
            let list = users.compactMap { $0 as? [String: Any] }
            let admin = list.first { (J.dict($0["Policy"])?["IsAdministrator"] as? Bool) == true } ?? list.first
            guard let id = J.str(admin?["Id"]) else { throw SourceError.unauthorized }
            userID = id
        } else {
            let json = try await request("Users/AuthenticateByName", method: "POST", body: ["Username": config.username, "Pw": password])
            guard let d = json as? [String: Any], let t = J.str(d["AccessToken"]), let u = J.str(J.dict(d["User"])?["Id"]) else {
                throw SourceError.unauthorized
            }
            token = t
            userID = u
        }
    }

    // MARK: Sincronización con el PC
    // Un documento en las preferencias de pantalla propias de la app, que solo ve este usuario
    // («client» admite como mucho 32 letras). Formato en Sync/SyncCenter.swift.

    private static let syncID = "justwatch-sync"
    /// Hora del servidor en la última respuesta (para no depender del reloj del iPhone).
    private(set) var serverDate: Date?

    private static let httpDate: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f
    }()

    /// Inicia sesión si hace falta y devuelve el id del usuario (el mismo en todos los equipos).
    func syncUserID() async throws -> String {
        try await login()
        guard let userID else { throw SourceError.unauthorized }
        return userID
    }

    /// Olvida la sesión (p. ej. tras un 401) para volver a entrar la próxima vez.
    func resetSession() {
        token = nil
        userID = nil
    }

    /// Sesión de AniList que guarda el plugin Ani-Sync de Jellyfin para este usuario (o nada si no hay plugin,
    /// el usuario no es administrador o no inició sesión en AniList desde el plugin).
    func aniSyncToken() async throws -> String? {
        let uid = try await syncUserID()
        let norm = { (s: String) in s.replacingOccurrences(of: "-", with: "").lowercased() }
        let json = try await request("Plugins/c78f11cf-93e6-4423-8c42-d2c255b70e47/Configuration")
        let users = (J.dict(json)?["UserConfig"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        guard let me = users.first(where: { J.str($0["UserId"]).map(norm) == norm(uid) }) else { return nil }
        let auths = (me["UserApiAuth"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        let al = auths.first { a in
            if let n = a["Name"] as? String { return n.lowercased() == "anilist" }
            return (a["Name"] as? Int) == 1
        }
        guard let t = al.flatMap({ J.str($0["AccessToken"]) }), !t.isEmpty else { return nil }
        return t
    }

    func loadSyncData() async throws -> String? {
        let uid = try await syncUserID()
        let json = try await request("DisplayPreferences/\(Self.syncID)", ["userId": uid, "client": Self.syncID])
        return J.dict(J.dict(json)?["CustomPrefs"])?["data"] as? String
    }

    func saveSyncData(_ data: String) async throws {
        let uid = try await syncUserID()
        _ = try await request("DisplayPreferences/\(Self.syncID)", ["userId": uid, "client": Self.syncID], method: "POST", body: [
            "CustomPrefs": ["data": data],
            "SortBy": "SortName",
            "SortOrder": "Ascending",
            "ScrollDirection": "Horizontal",
            "ShowBackdrop": false,
            "ShowSidebar": false,
            "RememberIndexing": false,
            "RememberSorting": false,
            "PrimaryImageHeight": 0,
            "PrimaryImageWidth": 0,
            "Client": Self.syncID,
        ])
    }

    /// Cambia el servidor de una imagen de Jellyfin por el de esta fuente (cada equipo puede usar otra dirección).
    func rebase(_ s: String?) -> URL? {
        guard let s else { return nil }
        if let r = s.range(of: "/Items/") { return URL(string: base.absoluteString + s[r.lowerBound...]) }
        return URL(string: s)
    }

    private func image(_ id: String, _ type: String, tag: String?) -> URL? {
        guard let tag else { return nil }
        let small = DataSaver.active   // ahorro de datos: portadas más pequeñas
        return URL(string: base.absoluteString + "/Items/\(id)/Images/\(type)?maxHeight=\(small ? 300 : 600)&quality=\(small ? 70 : 85)&tag=\(tag)")
    }

    func streamURL(id: String, type: String) -> URL? {
        guard let token else { return nil }
        let saver = DataSaver.active   // ahorro de datos: audio a 128 kbps, vídeo a ~480p y 1.5 Mbps
        if type == "Audio" {
            return URL(string: base.absoluteString + "/Audio/\(id)/universal?ApiKey=\(token)&UserId=\(userID ?? "")&DeviceId=\(Self.deviceID)&Container=mp3,aac,m4a,flac,alac&TranscodingContainer=ts&TranscodingProtocol=hls&AudioCodec=aac&MaxStreamingBitrate=\(saver ? 128_000 : 320_000)")
        }
        return URL(string: base.absoluteString + "/Videos/\(id)/master.m3u8?ApiKey=\(token)&MediaSourceId=\(id)&DeviceId=\(Self.deviceID)&PlaySessionId=\(UUID().uuidString)&VideoCodec=h264,hevc&AudioCodec=aac,mp3,ac3,eac3&TranscodingMaxAudioChannels=6&SegmentContainer=mp4&MaxStreamingBitrate=\(saver ? 1_500_000 : 40_000_000)&RequireAvc=false" + (saver ? "&MaxWidth=854&MaxHeight=480" : ""))
    }

    private func item(_ d: [String: Any], category: String?) -> MediaItem? {
        guard let id = J.str(d["Id"]), let name = J.str(d["Name"]), let type = J.str(d["Type"]) else { return nil }
        itemTypes[id] = type
        let kind: MediaKind = type == "Series" ? .series : (type == "TvChannel" ? .live : .movie)
        let tags = J.dict(d["ImageTags"])
        let backdrop = (d["BackdropImageTags"] as? [String])?.first
        var title = name
        if type == "Audio", let artist = (d["Artists"] as? [String])?.first { title = "\(artist) — \(name)" }
        return MediaItem(id: "\(config.id.uuidString):jf:\(id)", sourceID: config.id, remoteID: id, kind: kind, title: title,
                         posterURL: image(id, "Primary", tag: J.str(tags?["Primary"])) ?? image(J.str(d["AlbumId"]) ?? id, "Primary", tag: J.str(d["AlbumPrimaryImageTag"])),
                         backdropURL: image(id, "Backdrop", tag: backdrop),
                         categoryID: category, rating: J.double(d["CommunityRating"]), year: J.str(d["ProductionYear"]),
                         plot: J.str(d["Overview"]), containerExtension: type == "Audio" ? nil : "m3u8",
                         streamURL: kind == .series ? nil : streamURL(id: id, type: type))
    }

    private static let fields = "Overview,ProductionYear,CommunityRating,PrimaryImageAspectRatio"

    // MARK: MediaSource

    func validate() async throws -> AccountInfo? {
        try await login()
        let info = try? await request("System/Info/Public") as? [String: Any]
        return AccountInfo(status: J.str(info?["ServerName"]).map { "Jellyfin · \($0)" } ?? "Jellyfin")
    }

    func categories(kind: MediaKind) async throws -> [MediaCategory] {
        try await login()
        guard let uid = userID else { return [] }
        var out: [MediaCategory] = []
        let views = J.array((try await request("Users/\(uid)/Views") as? [String: Any])?["Items"])
        for v in views {
            guard let id = J.str(v["Id"]), let name = J.str(v["Name"]) else { continue }
            let ct = J.str(v["CollectionType"]) ?? "mixed"
            // Solo bibliotecas de vídeo: fuera música, fotos, libros, TV y colecciones.
            if ["music", "musicvideos", "playlists", "livetv", "books", "photos", "homevideos", "boxsets", "folders"].contains(ct) { continue }
            if name.range(of: "fotos|photos|im[aá]genes|m[uú]sica|music", options: [.regularExpression, .caseInsensitive]) != nil { continue }
            let k: MediaKind = ct == "tvshows" ? .series : .movie
            if k == kind { out.append(MediaCategory(sourceID: config.id, remoteID: "lib|\(ct)|\(id)", kind: k, name: name)) }
        }
        if kind == .movie {
            for p in try await playlists() {
                // Las listas de canciones van en Música, no aquí.
                let first = J.array((try? await request("Playlists/\(p.id)/Items", ["UserId": uid, "Limit": "1"]) as? [String: Any])?["Items"]).first
                if let t = J.str(first?["Type"]), ["Audio", "MusicVideo", "MusicAlbum", "Photo"].contains(t) { continue }
                out.append(MediaCategory(sourceID: config.id, remoteID: "pl||\(p.id)", kind: .movie, name: "Lista: \(p.name)"))
            }
        }
        return out
    }

    /// Listas de reproducción del usuario en Jellyfin.
    func playlists() async throws -> [(id: String, name: String)] {
        try await login()
        guard let uid = userID else { return [] }
        let json = try await request("Users/\(uid)/Items", ["IncludeItemTypes": "Playlist", "Recursive": "true", "SortBy": "SortName"])
        return J.array((json as? [String: Any])?["Items"]).compactMap { d in
            guard let id = J.str(d["Id"]), let name = J.str(d["Name"]) else { return nil }
            return (id, name)
        }
    }

    func items(in category: MediaCategory) async throws -> [MediaItem] {
        if let c = cache[category.remoteID] { return c }
        try await login()
        guard let uid = userID else { return [] }
        let parts = category.remoteID.components(separatedBy: "|")
        guard parts.count == 3 else { return [] }
        let json: Any
        if parts[0] == "pl" {
            json = try await request("Playlists/\(parts[2])/Items", ["UserId": uid, "Fields": Self.fields])
        } else {
            let types = parts[1] == "movies" ? "Movie" : parts[1] == "tvshows" ? "Series" : "Movie,Video,MusicVideo,Episode"
            json = try await request("Users/\(uid)/Items", ["ParentId": parts[2], "Recursive": "true", "IncludeItemTypes": types,
                                                             "SortBy": "DateCreated,SortName", "SortOrder": "Descending",
                                                             "Fields": Self.fields, "Limit": "500"])
        }
        let list = J.array((json as? [String: Any])?["Items"]).compactMap { item($0, category: category.remoteID) }
        cache[category.remoteID] = list
        return list
    }

    /// Elementos de una lista de Jellyfin para la pestaña Música.
    func playlistItems(_ id: String) async throws -> [MediaItem] {
        try await items(in: MediaCategory(sourceID: config.id, remoteID: "pl||\(id)", kind: .movie, name: ""))
    }

    func detail(for item: MediaItem) async throws -> MediaDetail {
        guard item.kind == .series else { return MediaDetail(item: item) }
        try await login()
        let json = try await request("Shows/\(item.remoteID)/Episodes", ["UserId": userID ?? "", "Fields": "Overview"])
        var seasons: [Int: [Episode]] = [:]
        for e in J.array((json as? [String: Any])?["Items"]) {
            guard let id = J.str(e["Id"]) else { continue }
            let s = J.int(e["ParentIndexNumber"]) ?? 1
            let n = J.int(e["IndexNumber"]) ?? (seasons[s]?.count ?? 0) + 1
            let tag = J.str(J.dict(e["ImageTags"])?["Primary"])
            seasons[s, default: []].append(Episode(id: id, season: s, number: n, title: J.str(e["Name"]) ?? "Episodio \(n)",
                                                   plot: J.str(e["Overview"]), stillURL: image(id, "Primary", tag: tag),
                                                   streamURL: streamURL(id: id, type: "Episode")))
        }
        return MediaDetail(item: item, seasons: seasons)
    }

    /// Pide a Jellyfin que escanee las bibliotecas (tras una descarga).
    func refreshLibrary() async {
        do {
            try await login()
            _ = try await request("Library/Refresh", method: "POST")
        } catch {}
    }

    func search(_ query: String) async throws -> [MediaItem] {
        try await login()
        guard let uid = userID else { return [] }
        let json = try await request("Users/\(uid)/Items", ["SearchTerm": query, "Recursive": "true", "Limit": "60",
                                                            "IncludeItemTypes": "Movie,Series,Video,MusicVideo,Audio", "Fields": Self.fields])
        return J.array((json as? [String: Any])?["Items"]).compactMap { item($0, category: nil) }
    }
}
