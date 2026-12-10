import SwiftUI
import WebKit

/// Seguimiento en AniList: marca episodios y capítulos al verlos/leerlos y permite dar favorito.
/// Nunca baja el progreso: solo escribe si el número nuevo es mayor que el guardado en AniList.
@MainActor
@Observable
final class AniList {
    static let shared = AniList()
    enum MediaType: String { case anime = "ANIME", manga = "MANGA" }
    struct Link: Codable, Hashable { let id: Int; let title: String; let total: Int?; var romaji: String? = nil; var english: String? = nil }
    struct Viewer: Hashable { let name: String; let avatar: URL? }

    private static let tokenKey = "anilist.token"
    private(set) var loggedIn = false
    private(set) var viewer: Viewer?
    var clientID: String = UserDefaults.standard.string(forKey: "anilist.clientID") ?? "" {
        didSet { UserDefaults.standard.set(clientID, forKey: "anilist.clientID") }
    }
    var auto: Bool = UserDefaults.standard.object(forKey: "anilist.auto") as? Bool ?? true {
        didSet { UserDefaults.standard.set(auto, forKey: "anilist.auto") }
    }
    /// Último aviso (p. ej. «AniList: Frieren · episodio 5»).
    var lastNotice: String?
    var error: String?

    @ObservationIgnored private var links: [String: Link] = Store.load([String: Link].self, key: "anilist.links.v1") ?? [:] {
        didSet { Store.save(links, key: "anilist.links.v1") }
    }
    @ObservationIgnored private var done: Set<String> = []
    @ObservationIgnored private var malIDs: [String: Int] = Store.load([String: Int].self, key: "anilist.mal.v1") ?? [:] {
        didSet { Store.save(malIDs, key: "anilist.mal.v1") }
    }

    private var token: String? { Keychain.get(Self.tokenKey) }
    /// Para la sincronización con el PC.
    var syncToken: String? { token }

    private init() {
        loggedIn = token?.isEmpty == false
        if loggedIn { Task { await loadViewer() } }
    }

    // MARK: Sesión

    func save(token: String) async {
        rejected = nil
        Keychain.set(token, for: Self.tokenKey)
        loggedIn = true
        SyncCenter.shared.noteAniListToken(token)
        await loadViewer()
    }

    func logout() {
        Keychain.delete(Self.tokenKey)
        loggedIn = false
        viewer = nil
        SyncCenter.shared.noteAniListToken("")
    }

    /// Token que AniList rechazó en este iPhone: no se vuelve a coger de la sincronización ni del plugin.
    @ObservationIgnored private var rejected: String? = UserDefaults.standard.string(forKey: "anilist.rejected") {
        didSet { UserDefaults.standard.set(rejected, forKey: "anilist.rejected") }
    }
    func isRejected(_ token: String) -> Bool { !token.isEmpty && token == rejected }

    /// AniList rechazó la sesión: se cierra solo aquí, sin avisar al PC (allí puede seguir valiendo).
    private func dropRejected() {
        rejected = token
        Keychain.delete(Self.tokenKey)
        loggedIn = false
        viewer = nil
    }

    /// Sesión que llega del PC por la sincronización de Jellyfin (no se vuelve a anunciar).
    func adoptSynced(token: String) async {
        guard token != (self.token ?? ""), !isRejected(token) else { return }
        if token.isEmpty {
            Keychain.delete(Self.tokenKey); loggedIn = false; viewer = nil
        } else {
            Keychain.set(token, for: Self.tokenKey); loggedIn = true
            await loadViewer()
        }
    }

    private func loadViewer() async {
        do {
            let d = try await gql("query { Viewer { name avatar { large } } }")
            let v = (d["Viewer"] as? [String: Any]) ?? [:]
            viewer = Viewer(name: v["name"] as? String ?? "AniList", avatar: ((v["avatar"] as? [String: Any])?["large"] as? String).flatMap(URL.init))
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }

    // MARK: GraphQL

    /// Consulta para otras pantallas (calendario, avisos).
    func query(_ query: String, _ vars: [String: Any] = [:]) async throws -> [String: Any] { try await gql(query, vars) }

    private func gql(_ query: String, _ vars: [String: Any] = [:]) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: "https://graphql.anilist.co")!)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token { req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        req.httpBody = try JSONSerialization.data(withJSONObject: ["query": query, "variables": vars])
        let (data, response) = try await URLSession.shared.data(for: req)
        let json = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if let errs = json["errors"] as? [[String: Any]], let msg = errs.first?["message"] as? String {
            let status = (response as? HTTPURLResponse)?.statusCode
            if status == 401 || (status == 400 && msg.lowercased().contains("token")) { dropRejected() }
            throw NSError(domain: "AniList", code: 1, userInfo: [NSLocalizedDescriptionKey: "AniList: \(msg)"])
        }
        return (json["data"] as? [String: Any]) ?? [:]
    }

    /// Temporada escrita en el título («S3», «Temporada 2», «2nd Season»…), o 0.
    static func season(in t: String) -> Int {
        for p in [#"(?i)(?:\bs|temporada|season)\s*(\d+)\b"#, #"(?i)\b(\d+)(?:st|nd|rd|th)\s+season"#] {
            if let r = t.range(of: p, options: .regularExpression),
               let n = t[r].range(of: #"\d+"#, options: .regularExpression) { return Int(t[r][n]) ?? 0 }
        }
        return 0
    }

    /// Formato que indica el título (película, especial, OVA…).
    static func format(in t: String) -> String? {
        func has(_ p: String) -> Bool { t.range(of: p, options: [.regularExpression, .caseInsensitive]) != nil }
        if has(#"pel[ií]cula|\bmovie\b|\bfilm\b|gekijouban"#) { return "MOVIE" }
        if has(#"\bspecials?\b|\bespecial(es)?\b"#) { return "SPECIAL" }
        if has(#"\bova\b"#) { return "OVA" }
        if has(#"\bona\b"#) { return "ONA" }
        return nil
    }

    /// Título limpio para buscar en AniList: sin idioma del doblaje, etiquetas ni formato, y la temporada como «Season N».
    static func searchTitle(_ t: String) -> String {
        var s = t
        for p in [#"\[[^\]]*\]|\([^)]*\)|~[^~]*~"#,
                  #"(?i)\b(audio\s+)?(latino|castellano|español|espanol|japon[eé]s)\b"#,
                  #"(?i)\b(sub(titulado)?|dub(lado)?|sin censura|uncensored|hd|fhd|1080p|720p)\b"#,
                  #"(?i)\b(la\s+)?pel[ií]cula\b|\bthe\s+movie\b|\bmovie\b|\bspecials?\b|\bespecial(es)?\b|\bova\b|\bona\b"#,
                  #"(?i)(?:\bs|temporada|season)\s*\d+\b|\b\d+(?:st|nd|rd|th)\s+season"#,
                  #"(?i)(cap[ií]tulo|episodio|episode|ep)\s*\d+"#] {
            s = s.replacingOccurrences(of: p, with: " ", options: .regularExpression)
        }
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"[;:,.\-–—\s]+$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        let n = season(in: t)
        if n > 1 { s += " Season \(n)" }
        return s.isEmpty ? t : s
    }

    /// Clave para recordar el enlace (cada temporada y formato por separado).
    static func normalize(_ t: String) -> String {
        (format(in: t).map { $0.lowercased() + ":" } ?? "") + searchTitle(t).lowercased()
            .replacingOccurrences(of: #"[^a-z0-9áéíóúñ]+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Variantes del título: limpio, sin subtítulo («Takagi-san: Experta…» → «Takagi-san») y el original.
    static func candidates(_ title: String) -> [String] {
        let clean = searchTitle(title)
        let head = clean.components(separatedBy: CharacterSet(charactersIn: ":;|")).first?.trimmingCharacters(in: .whitespaces) ?? clean
        var out: [String] = []
        for c in [clean, head.count >= 3 ? head : "", title] where !c.isEmpty && !out.contains(c) { out.append(c) }
        return out
    }

    /// Busca (una vez) a qué obra de AniList corresponde un título local.
    func link(for title: String, type: MediaType) async throws -> Link? {
        let key = "v3:\(type.rawValue):\(Self.normalize(title))"
        if let l = links[key] { return l }
        let q = "query($q:String,$t:MediaType){ Page(perPage:8){ media(search:$q,type:$t){ id episodes chapters format title { romaji english } } } }"
        let fmt = type == .anime ? Self.format(in: title) : nil
        var found: [String: Any]?
        for c in Self.candidates(title) {
            let d = try await gql(q, ["q": c, "t": type.rawValue])
            let list = ((d["Page"] as? [String: Any])?["media"] as? [[String: Any]]) ?? []
            guard !list.isEmpty else { continue }
            found = (fmt.flatMap { f in list.first { ($0["format"] as? String) == f } })
                ?? (fmt == nil ? list.first { ($0["format"] as? String) == "TV" } : nil)
                ?? list.first
            break
        }
        guard let m = found, let id = m["id"] as? Int else { return nil }
        let t = (m["title"] as? [String: Any])
        let l = Link(id: id, title: (t?["english"] as? String) ?? (t?["romaji"] as? String) ?? title,
                     total: (m["episodes"] as? Int) ?? (m["chapters"] as? Int),
                     romaji: t?["romaji"] as? String, english: t?["english"] as? String)
        links[key] = l
        return l
    }

    /// Nombres estándar (romaji e inglés) de una obra, o nil si AniList no la tiene.
    func standardNames(for title: String, type: MediaType) async -> (romaji: String, english: String?)? {
        guard let l = try? await link(for: title, type: type) else { return nil }
        if let r = l.romaji { return (r, l.english) }
        guard let d = try? await gql("query($m:Int){ Media(id:$m){ title { romaji english } } }", ["m": l.id]),
              let t = (d["Media"] as? [String: Any])?["title"] as? [String: Any], let r = t["romaji"] as? String else { return nil }
        return (r, t["english"] as? String)
    }

    /// Progreso guardado en AniList (episodios/capítulos vistos), o nil sin sesión o sin entrada.
    func progress(for title: String, type: MediaType) async -> Int? {
        guard loggedIn, let l = try? await link(for: title, type: type),
              let d = try? await gql("query($m:Int){ Media(id:$m){ mediaListEntry { progress } } }", ["m": l.id]) else { return nil }
        return ((d["Media"] as? [String: Any])?["mediaListEntry"] as? [String: Any])?["progress"] as? Int
    }

    // MARK: Escaparate (Inicio)

    struct Showcase: Identifiable, Hashable {
        let id: Int
        let romaji: String
        let english: String?
        let banner: URL?
        let cover: URL?
        let color: String?
        let synopsis: String
        let genres: [String]
        let score: Int?
        let format: String?
        let count: Int?
        let isManga: Bool
        /// Para buscar en las fuentes: inglés si lo hay, si no romaji.
        var searchName: String { english?.isEmpty == false ? english! : romaji }
        /// Nombre principal: inglés si lo hay, si no romaji.
        var mainName: String { searchName }
    }
    enum ShowcaseKind: String { case trending, popular, manga }
    @ObservationIgnored private var showcaseCache: [String: [Showcase]] = [:]

    /// Estrenos, populares del último año o manga en tendencia (sin sesión). Se guarda en memoria.
    func showcase(_ kind: ShowcaseKind, adult: Bool = false) async -> [Showcase] {
        let key = "\(kind.rawValue):\(adult)"
        if let c = showcaseCache[key] { return c }
        let fields = "id type title { romaji english } bannerImage coverImage { extraLarge large color } description(asHtml:false) genres averageScore format episodes chapters"
        let year = Calendar.current.component(.year, from: Date()) - 1
        let q: String
        switch kind {
        case .manga: q = "query($a:Boolean){ Page(perPage:24){ media(type:MANGA, sort:TRENDING_DESC, isAdult:$a, countryOfOrigin:\"JP\"){ \(fields) } } }"
        case .trending: q = "query($a:Boolean){ Page(perPage:24){ media(type:ANIME, sort:TRENDING_DESC, status:RELEASING, isAdult:$a){ \(fields) } } }"
        case .popular: q = "query($a:Boolean){ Page(perPage:24){ media(type:ANIME, sort:POPULARITY_DESC, status_in:[RELEASING,FINISHED], startDate_greater:\(year * 10000), isAdult:$a){ \(fields) } } }"
        }
        guard let d = try? await gql(q, ["a": adult]),
              let media = (d["Page"] as? [String: Any])?["media"] as? [[String: Any]] else { return [] }
        let list: [Showcase] = media.compactMap { m in
            guard let id = m["id"] as? Int, let t = m["title"] as? [String: Any], let r = t["romaji"] as? String else { return nil }
            let cover = m["coverImage"] as? [String: Any]
            let raw = (m["description"] as? String) ?? ""
            let clean = raw.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .replacingOccurrences(of: "\n\n", with: "\n")
            return Showcase(id: id, romaji: r, english: t["english"] as? String,
                            banner: (m["bannerImage"] as? String).flatMap(URL.init(string:)),
                            cover: ((cover?["extraLarge"] as? String) ?? (cover?["large"] as? String)).flatMap(URL.init(string:)),
                            color: cover?["color"] as? String, synopsis: clean,
                            genres: (m["genres"] as? [String]) ?? [], score: m["averageScore"] as? Int,
                            format: m["format"] as? String,
                            count: (m["episodes"] as? Int) ?? (m["chapters"] as? Int),
                            isManga: (m["type"] as? String) == "MANGA")
        }
        if !list.isEmpty { showcaseCache[key] = list }
        return list
    }

    @ObservationIgnored private var altCache: [String: [String]] = [:]

    /// Otros nombres (inglés y romaji) de lo que se busca, para encontrarlo en fuentes que usan el otro.
    func altNames(_ q: String) async -> [String] {
        let key = q.trimmingCharacters(in: .whitespaces).lowercased()
        if let c = altCache[key] { return c }
        guard let d = try? await gql("query($q:String){ Page(perPage:1){ media(search:$q, sort:SEARCH_MATCH){ title { romaji english } } } }", ["q": q]),
              let m = ((d["Page"] as? [String: Any])?["media"] as? [[String: Any]])?.first,
              let t = m["title"] as? [String: Any] else { return [] }
        let out = [t["english"] as? String, t["romaji"] as? String].compactMap { $0 }
            .filter { !$0.isEmpty && $0.lowercased() != key }
        altCache[key] = out
        return out
    }

    // MARK: Mi lista (página de AniList)

    struct Profile: Hashable { let id: Int; let name: String; let avatar: URL?; let banner: URL?; let count: Int; let episodes: Int; let minutes: Int }
    struct Entry: Identifiable, Hashable {
        let id: Int
        let mediaID: Int
        var progress: Int
        let total: Int?
        let english: String?
        let romaji: String
        let cover: URL?
        let nextEpisode: Int?
        let nextInDays: Int?
        var name: String { english?.isEmpty == false ? english! : romaji }
    }

    func profile() async throws -> Profile {
        let d = try await gql("query { Viewer { id name avatar { large } bannerImage statistics { anime { count episodesWatched minutesWatched } } } }")
        let v = (d["Viewer"] as? [String: Any]) ?? [:]
        let st = ((v["statistics"] as? [String: Any])?["anime"] as? [String: Any]) ?? [:]
        return Profile(id: v["id"] as? Int ?? 0, name: v["name"] as? String ?? "AniList",
                       avatar: ((v["avatar"] as? [String: Any])?["large"] as? String).flatMap(URL.init(string:)),
                       banner: (v["bannerImage"] as? String).flatMap(URL.init(string:)),
                       count: st["count"] as? Int ?? 0, episodes: st["episodesWatched"] as? Int ?? 0, minutes: st["minutesWatched"] as? Int ?? 0)
    }

    /// Lista de anime del usuario con un estado (CURRENT, PLANNING, COMPLETED, PAUSED).
    func myList(user: Int, status: String) async throws -> [Entry] {
        let q = "query($u:Int,$s:MediaListStatus){ MediaListCollection(userId:$u,type:ANIME,status:$s,sort:UPDATED_TIME_DESC){ lists { entries { id progress media { id episodes title { romaji english } coverImage { large } nextAiringEpisode { episode timeUntilAiring } } } } } }"
        let d = try await gql(q, ["u": user, "s": status])
        let lists = ((d["MediaListCollection"] as? [String: Any])?["lists"] as? [[String: Any]]) ?? []
        return lists.flatMap { ($0["entries"] as? [[String: Any]]) ?? [] }.compactMap { e in
            guard let id = e["id"] as? Int, let m = e["media"] as? [String: Any], let mid = m["id"] as? Int,
                  let t = m["title"] as? [String: Any], let r = t["romaji"] as? String else { return nil }
            let next = m["nextAiringEpisode"] as? [String: Any]
            return Entry(id: id, mediaID: mid, progress: e["progress"] as? Int ?? 0, total: m["episodes"] as? Int,
                         english: t["english"] as? String, romaji: r,
                         cover: ((m["coverImage"] as? [String: Any])?["large"] as? String).flatMap(URL.init(string:)),
                         nextEpisode: next?["episode"] as? Int,
                         nextInDays: (next?["timeUntilAiring"] as? Int).map { Int(ceil(Double($0) / 86400)) })
        }
    }

    /// Cambia el progreso a mano (+1 / −1 en la página de AniList).
    func setProgress(mediaID: Int, progress: Int, total: Int?) async throws {
        let status = (total.map { progress >= $0 } ?? false) ? "COMPLETED" : "CURRENT"
        _ = try await gql("mutation($m:Int,$p:Int,$s:MediaListStatus){ SaveMediaListEntry(mediaId:$m,progress:$p,status:$s){ id } }",
                          ["m": mediaID, "p": progress, "s": status])
    }

    /// Id de MyAnimeList de un anime (lo pide AniSkip). Funciona sin sesión de AniList.
    func malID(for title: String) async throws -> Int? {
        let key = Self.normalize(title)
        if let id = malIDs[key] { return id }
        guard let l = try await link(for: title, type: .anime) else { return nil }
        let d = try await gql("query($m:Int){ Media(id:$m){ idMal } }", ["m": l.id])
        guard let id = (d["Media"] as? [String: Any])?["idMal"] as? Int else { return nil }
        malIDs[key] = id
        return id
    }

    /// Marca el episodio/capítulo `number` si es mayor que el progreso actual en AniList.
    func track(title: String, number: Int, type: MediaType) {
        guard loggedIn, auto, number > 0 else { return }
        let onceKey = "\(type.rawValue):\(Self.normalize(title)):\(number)"
        guard !done.contains(onceKey) else { return }
        done.insert(onceKey)
        Task {
            do {
                guard let l = try await link(for: title, type: type) else { return }
                let d = try await gql("query($m:Int){ Media(id:$m){ mediaListEntry { progress status } } }", ["m": l.id])
                let entry = (d["Media"] as? [String: Any])?["mediaListEntry"] as? [String: Any]
                let current = entry?["progress"] as? Int ?? 0
                guard number > current else { return }
                let finished = l.total.map { number >= $0 } ?? false
                let wasDone = (entry?["status"] as? String) == "COMPLETED"
                let status = finished || wasDone ? "COMPLETED" : "CURRENT"
                _ = try await gql("mutation($m:Int,$p:Int,$s:MediaListStatus){ SaveMediaListEntry(mediaId:$m,progress:$p,status:$s){ id } }",
                                  ["m": l.id, "p": number, "s": status])
                lastNotice = "AniList: \(l.title) · \(type == .anime ? "episodio" : "capítulo") \(number)"
            } catch {
                done.remove(onceKey)
                self.error = error.localizedDescription
            }
        }
    }

    /// Estados de AniList con su nombre en español.
    static let statuses: [(id: String, anime: String, manga: String)] = [
        ("CURRENT", "Viendo", "Leyendo"), ("PLANNING", "Planeado", "Planeado"), ("COMPLETED", "Completado", "Completado"),
        ("REPEATING", "Volviendo a ver", "Releyendo"), ("PAUSED", "Pausado", "Pausado"), ("DROPPED", "Abandonado", "Abandonado"),
    ]
    static func statusName(_ id: String, _ type: MediaType) -> String {
        statuses.first { $0.id == id }.map { type == .anime ? $0.anime : $0.manga } ?? ""
    }

    /// Nota del 1 al 10 (0 = sin nota) y estado ("" = no está en su lista).
    func myEntry(title: String, type: MediaType) async -> (score: Int, status: String) {
        guard loggedIn, let l = try? await link(for: title, type: type),
              let d = try? await gql("query($m:Int){ Media(id:$m){ mediaListEntry { score(format: POINT_10) status } } }", ["m": l.id]),
              let e = (d["Media"] as? [String: Any])?["mediaListEntry"] as? [String: Any] else { return (0, "") }
        let sc = (e["score"] as? NSNumber)?.doubleValue ?? 0
        return (Int(sc.rounded()), e["status"] as? String ?? "")
    }

    /// Cambia el estado en su lista ("" lo quita de la lista).
    func setStatus(title: String, type: MediaType, status: String) async throws {
        guard let l = try await link(for: title, type: type) else {
            throw NSError(domain: "AniList", code: 2, userInfo: [NSLocalizedDescriptionKey: "No encontré «\(title)» en AniList."])
        }
        if status.isEmpty {
            let d = try await gql("query($m:Int){ Media(id:$m){ mediaListEntry { id } } }", ["m": l.id])
            if let id = ((d["Media"] as? [String: Any])?["mediaListEntry"] as? [String: Any])?["id"] as? Int {
                _ = try await gql("mutation($i:Int){ DeleteMediaListEntry(id:$i){ deleted } }", ["i": id])
            }
        } else {
            _ = try await gql("mutation($m:Int,$s:MediaListStatus){ SaveMediaListEntry(mediaId:$m, status:$s){ id } }", ["m": l.id, "s": status])
        }
    }

    /// Puntúa del 1 al 10 (0 quita la nota). Si no estaba en su lista, AniList lo añade.
    func setScore(title: String, type: MediaType, score: Int) async throws {
        guard let l = try await link(for: title, type: type) else {
            throw NSError(domain: "AniList", code: 2, userInfo: [NSLocalizedDescriptionKey: "No encontré «\(title)» en AniList."])
        }
        _ = try await gql("mutation($m:Int,$s:Int){ SaveMediaListEntry(mediaId:$m, scoreRaw:$s){ id } }",
                          ["m": l.id, "s": max(0, min(10, score)) * 10])
    }

    func isFavourite(title: String, type: MediaType) async -> Bool {
        guard loggedIn, let l = try? await link(for: title, type: type),
              let d = try? await gql("query($m:Int){ Media(id:$m){ isFavourite } }", ["m": l.id]) else { return false }
        return ((d["Media"] as? [String: Any])?["isFavourite"] as? Bool) ?? false
    }

    func toggleFavourite(title: String, type: MediaType) async throws {
        guard let l = try await link(for: title, type: type) else {
            throw NSError(domain: "AniList", code: 2, userInfo: [NSLocalizedDescriptionKey: "No encontré «\(title)» en AniList."])
        }
        let arg = type == .anime ? "animeId" : "mangaId"
        _ = try await gql("mutation($m:Int){ ToggleFavourite(\(arg):$m){ anime { pageInfo { total } } } }", ["m": l.id])
    }

    /// Saca el número de episodio/capítulo de un nombre («Episodio 12», «Cap. 3.5», «#7»…).
    static func number(in name: String) -> Int? {
        let patterns = [#"(?:ep(?:isod(?:e|io))?|cap(?:[ií]tulo)?|ch(?:apter)?|#)\s*\.?\s*(\d+)"#, #"(\d+)(?!.*\d)"#]
        for p in patterns {
            if let r = name.range(of: p, options: [.regularExpression, .caseInsensitive]) {
                let digits = name[r].filter(\.isNumber)
                if let n = Int(digits.suffix(5)) { return n }
            }
        }
        return nil
    }
}

// MARK: - Inicio de sesión

struct AniListLoginView: View {
    @Environment(\.dismiss) private var dismiss
    let clientID: String

    var body: some View {
        NavigationStack {
            AniListWeb(clientID: clientID) { token in
                Task { await AniList.shared.save(token: token); dismiss() }
            }
            .ignoresSafeArea(edges: .bottom)
            .navigationTitle("AniList")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancelar") { dismiss() } } }
        }
    }
}

private struct AniListWeb: UIViewRepresentable {
    let clientID: String
    var onToken: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onToken: onToken) }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView()
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: URL(string: "https://anilist.co/api/v2/oauth/authorize?client_id=\(clientID)&response_type=token")!))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onToken: (String) -> Void
        private var done = false
        init(onToken: @escaping (String) -> Void) { self.onToken = onToken }

        private func check(_ url: URL?) {
            guard !done, let frag = url?.fragment, frag.contains("access_token=") else { return }
            let parts = Dictionary(frag.split(separator: "&").compactMap { kv -> (String, String)? in
                let p = kv.split(separator: "=", maxSplits: 1).map(String.init)
                return p.count == 2 ? (p[0], p[1]) : nil
            }, uniquingKeysWith: { a, _ in a })
            guard let t = parts["access_token"], !t.isEmpty else { return }
            done = true
            onToken(t)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            check(navigationAction.request.url)
            decisionHandler(.allow)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { check(webView.url) }
    }
}

// MARK: - Ajustes y botón de favorito

struct AniListSettingsSection: View {
    @State private var al = AniList.shared
    @State private var sync = SyncCenter.shared
    @State private var showLogin = false

    var body: some View {
        Section {
            if al.loggedIn {
                HStack(spacing: 12) {
                    RemoteImage(url: al.viewer?.avatar).frame(width: 40, height: 40).clipShape(Circle())
                    Text(al.viewer?.name ?? "Sesión iniciada").font(.headline)
                }
                Toggle("Marcar episodios y capítulos solo", isOn: $al.auto)
                Button("Cerrar sesión", role: .destructive) { al.logout() }
            } else {
                Button {
                    Task { await sync.syncNow(manual: true) }
                } label: {
                    Label(sync.busy ? "Buscando la sesión…" : "Traer la sesión del PC o de Jellyfin", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(sync.busy || sync.home == nil)
                if sync.home == nil {
                    Text("Añada su servidor Jellyfin en Ajustes › Jellyfin para que la sesión llegue sola.").font(.caption).foregroundStyle(.secondary)
                } else if let e = sync.aniListNote {
                    Text(e).font(.caption).foregroundStyle(.secondary)
                }
                TextField("ID de cliente de AniList", text: $al.clientID)
                    .keyboardType(.numberPad)
                Button { showLogin = true } label: { Label("Iniciar sesión con AniList", systemImage: "person.crop.circle.badge.checkmark") }
                    .disabled(al.clientID.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let e = al.error { Text(e).font(.caption).foregroundStyle(.orange) }
        } header: {
            Text("AniList")
        } footer: {
            Text("Al ver el 85 % de un episodio de anime o terminar un capítulo de manga se marca en AniList. Solo sube el progreso, nunca lo baja, así que convive con el plugin de Jellyfin. Si ya inició sesión en el PC o en el plugin Ani-Sync de Jellyfin, la sesión llega sola; si no, el ID de cliente es el mismo que usa en el escritorio (redirección https://anilist.co/api/v2/oauth/pin).")
        }
        .fullScreenCover(isPresented: $showLogin) { AniListLoginView(clientID: al.clientID.trimmingCharacters(in: .whitespaces)) }
    }
}

/// Estrella de favorito en AniList para una ficha de anime o manga.
struct AniListFavButton: View {
    let title: String
    let type: AniList.MediaType
    @State private var al = AniList.shared
    @State private var fav = false
    @State private var busy = false

    var body: some View {
        if al.loggedIn {
            HStack(spacing: 8) {
                AniListScoreMenu(title: title, type: type)
                star
            }
        }
    }

    private var star: some View {
            Button {
                busy = true
                Task {
                    do { try await al.toggleFavourite(title: title, type: type); fav.toggle() } catch { al.error = error.localizedDescription }
                    busy = false
                }
            } label: {
                Image(systemName: fav ? "star.fill" : "star")
                    .foregroundStyle(fav ? .yellow : .white)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: fav)
                    .padding(8)
                    .background(.ultraThinMaterial, in: Circle())
                    .opacity(busy ? 0.5 : 1)
            }
            .disabled(busy)
            .sensoryFeedback(.success, trigger: fav)
            .task(id: title) { fav = await al.isFavourite(title: title, type: type) }
    }
}

/// Estado y nota del 1 al 10 en AniList, junto a la estrella de favorito.
struct AniListScoreMenu: View {
    let title: String
    let type: AniList.MediaType
    @State private var al = AniList.shared
    @State private var score = 0
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        Menu {
            Section("Estado en AniList") {
                ForEach(AniList.statuses, id: \.id) { s in
                    Button { setStatus(s.id) } label: {
                        let n = type == .anime ? s.anime : s.manga
                        if s.id == status { Label(n, systemImage: "checkmark") } else { Text(n) }
                    }
                }
                if !status.isEmpty { Button("Quitar de mi lista", role: .destructive) { setStatus("") } }
            }
            Menu {
                ForEach((1...10).reversed(), id: \.self) { n in
                    Button { pick(n) } label: {
                        if n == score { Label("\(n)", systemImage: "checkmark") } else { Text("\(n)") }
                    }
                }
                if score > 0 { Button("Quitar nota", role: .destructive) { pick(0) } }
            } label: {
                Label(score > 0 ? "Nota: \(score)/10" : "Puntuar (1–10)", systemImage: "star.leadinghalf.filled")
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: score > 0 || !status.isEmpty ? "star.circle.fill" : "star.circle")
                if score > 0 { Text("\(score)").font(.footnote.weight(.bold)).monospacedDigit() }
            }
            .foregroundStyle(score > 0 || !status.isEmpty ? Color(red: 0.48, green: 0.64, blue: 1) : .white)
            .padding(.horizontal, score > 0 ? 10 : 8).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .opacity(busy ? 0.5 : 1)
        }
        .disabled(busy)
        .sensoryFeedback(.selection, trigger: score)
        .sensoryFeedback(.selection, trigger: status)
        .task(id: title) { (score, status) = await al.myEntry(title: title, type: type) }
    }

    private func pick(_ n: Int) {
        busy = true
        Task {
            do {
                try await al.setScore(title: title, type: type, score: n)
                score = n
                if status.isEmpty { status = "CURRENT" }
                al.lastNotice = n > 0 ? "AniList: \(title) · \(n)/10" : "AniList: nota quitada"
            } catch { al.error = error.localizedDescription }
            busy = false
        }
    }

    private func setStatus(_ id: String) {
        busy = true
        Task {
            do {
                try await al.setStatus(title: title, type: type, status: id)
                status = id
                if id.isEmpty { score = 0 }
                al.lastNotice = id.isEmpty ? "AniList: quitado de su lista" : "AniList: \(title) · \(AniList.statusName(id, type))"
            } catch { al.error = error.localizedDescription }
            busy = false
        }
    }
}
