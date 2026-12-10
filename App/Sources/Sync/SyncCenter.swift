import SwiftUI
import UIKit
import Observation

/*
 Sincronización con Just-Play del PC a través de Jellyfin (el mismo usuario en los dos equipos).
 Se sincroniza «Continuar viendo» y «Mi lista» de Jellyfin, Xtream y las fuentes integradas.

 En Jellyfin hay un solo documento, en las preferencias de pantalla propias de la app ("justwatch-sync"),
 con el mismo formato que desktop/src/lib/sync.ts:
   { v: 1, p: { <clave>: SyncProgress }, f: { <clave>: SyncFavorite } }
 Claves neutras, iguales en los dos equipos:
   - fuentes integradas: "ext:<id>:<url>";
   - Jellyfin y Xtream: "<fuente>|<tipo>|<id>" y "<fuente>|ep|<id del episodio>", donde <fuente> es
     "jf:<id del usuario de Jellyfin>" o "xt:<usuario de Xtream>" (cada equipo guarda sus fuentes con otro id).
 Gana el registro con la hora más reciente (`at`, en ms, corregida con la hora del servidor). Lo que el usuario quita
 se queda 60 días como `gone` para que el otro equipo también lo quite. Los enlaces de Jellyfin y Xtream no viajan
 (llevan la sesión o la contraseña): cada equipo los rehace con los suyos.
 Este iPhone guarda un diario con su última versión de cada registro (con el id local de la fuente en `sid`).
*/

protocol SyncRecord: Codable, Hashable {
    var at: Double { get set }
    var gone: Bool? { get set }
}

struct SyncAnime: Codable, Hashable {
    var series: String
    var episode: Double
    var adult: Bool?
    var label: String?
}

/// Un episodio o película de «Continuar viendo».
struct SyncProgress: SyncRecord {
    var at: Double
    var gone: Bool?
    var pos: Double
    var dur: Double
    var t: String
    var s: String?
    var p: String?
    var a: SyncAnime?
    /// Fuentes integradas: el vídeo y sus cabeceras.
    var u: String?
    var h: [String: String]?
    /// Jellyfin/Xtream: fuente (neutra en Jellyfin, local en el diario), tipo, id, extensión, tipo de Jellyfin y categoría.
    var src: String?
    var sid: String?
    var k: String?
    var r: String?
    var x: String?
    var ty: String?
    var cat: String?
    /// La serie (o la ficha de la fuente integrada): id/enlace, título y portada.
    var sr: String?
    var st: String?
    var sp: String?

    var finished: Bool { dur > 0 && pos / dur > 0.95 }
}

/// Algo de «Mi lista».
struct SyncFavorite: SyncRecord {
    var at: Double
    var gone: Bool?
    var t: String
    var p: String?
    /// +18
    var n: Bool?
    var src: String?
    var sid: String?
    var k: String?
    var r: String?
    var x: String?
    var cat: String?
    /// Fuentes integradas: id de la extensión, enlace de la ficha y apartado.
    var e: String?
    var l: String?
    var c: String?
}

/// Sesión de AniList compartida entre equipos (token vacío = cerró sesión).
struct SyncToken: Codable, Equatable {
    var t: String
    var at: Double
}

struct SyncDoc: Codable {
    var v = 1
    var p: [String: SyncProgress] = [:]
    var f: [String: SyncFavorite] = [:]
    var al: SyncToken?

    init() {}

    /// Un registro que no se pueda leer se salta, en vez de estropear todo el documento.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        v = try c.decodeIfPresent(Int.self, forKey: .v) ?? 0
        p = (try? c.decodeIfPresent([String: Lossy<SyncProgress>].self, forKey: .p))?.compactMapValues(\.value) ?? [:]
        f = (try? c.decodeIfPresent([String: Lossy<SyncFavorite>].self, forKey: .f))?.compactMapValues(\.value) ?? [:]
        al = try? c.decodeIfPresent(SyncToken.self, forKey: .al)
    }
}

private struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

enum SyncError: LocalizedError {
    case damaged, version
    var errorDescription: String? {
        switch self {
        case .damaged: "El documento de sincronización de Jellyfin está dañado."
        case .version: "Jellyfin tiene datos de otra versión de Just-Play: actualice la app en los dos equipos."
        }
    }
}

@MainActor
private final class BackgroundTaskBox { var id: UIBackgroundTaskIdentifier = .invalid }

@MainActor
@Observable
final class SyncCenter {
    static let shared = SyncCenter()

    var enabled: Bool = UserDefaults.standard.object(forKey: "sync.enabled") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "sync.enabled")
            if enabled { schedule(after: 1) }
        }
    }
    private(set) var busy = false
    private(set) var lastSync: Date? = UserDefaults.standard.object(forKey: "sync.last") as? Date
    private(set) var lastError: String?
    /// Por qué no llegó la sesión de AniList (para Ajustes › AniList).
    private(set) var aniListNote: String?

    @ObservationIgnored private weak var model: AppModel?
    @ObservationIgnored private var journal: SyncDoc = Store.load(SyncDoc.self, key: "sync.journal.v1") ?? SyncDoc()
    @ObservationIgnored private var skew: Double = UserDefaults.standard.double(forKey: "sync.skew")
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var due = Date.distantFuture
    @ObservationIgnored private var dueLong = false
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false

    private init() {}

    func attach(_ model: AppModel) { self.model = model }

    /// Dónde se guarda: la primera fuente Jellyfin.
    var home: SourceConfig? { model?.sources.first { $0.kind == .jellyfin } }

    var statusText: String {
        if busy { return "Sincronizando…" }
        if let lastError { return lastError }
        guard let lastSync else { return "Todavía no" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "es")
        return f.localizedString(for: lastSync, relativeTo: .now)
    }

    /// Hora del servidor, en ms.
    private var now: Double { (Date().timeIntervalSince1970 * 1000 + skew).rounded() }

    /// Iniciar o cerrar sesión en AniList en este iPhone: se lleva al PC en la próxima sincronización.
    func noteAniListToken(_ token: String) {
        journal.al = SyncToken(t: token, at: now)
        saveJournal()
        schedule(after: 2)
    }
    private static func round1(_ n: Double) -> Double { n.isFinite ? (n * 10).rounded() / 10 : 0 }

    // MARK: Lo que cambia en este iPhone

    func noteFavorite(_ item: MediaItem, removed: Bool) {
        guard var r = favRecord(item, at: now) else { return }
        if removed { r.gone = true }
        journal.f[item.id] = r
        saveJournal()
        schedule(after: 3)
    }

    func noteExtFavorite(_ entry: SavedEntry, removed: Bool) {
        guard let key = Self.extKey(entry), var r = extRecord(entry, at: now) else { return }
        if removed { r.gone = true }
        journal.f[key] = r
        saveJournal()
        schedule(after: 3)
    }

    func noteProgress(_ request: PlaybackRequest, position: Double, duration: Double) {
        guard let r = progressRecord(key: request.key, item: request.item, url: request.url, title: request.title,
                                     subtitle: request.subtitle, headers: request.headers, anime: request.anime,
                                     position: position, duration: duration, at: now) else { return }
        journal.p[request.key] = r
        saveJournal()
        schedule(after: 60, long: true)   // mientras se ve, espera a que se pare un rato
    }

    func noteRemoved(_ entry: ProgressEntry) {
        guard var r = journal.p[entry.key] ?? record(entry) else { return }
        r.gone = true
        r.at = now
        journal.p[entry.key] = r
        saveJournal()
        schedule(after: 3)
    }

    /// Al quitar una fuente, lo suyo deja de sincronizarse desde aquí (en el otro equipo sigue).
    func forget(source id: UUID) {
        let sid = id.uuidString
        journal.p = journal.p.filter { $0.value.sid != sid }
        journal.f = journal.f.filter { $0.value.sid != sid }
        saveJournal()
    }

    private func saveJournal() { Store.save(journal, key: "sync.journal.v1") }

    private static func extKey(_ e: SavedEntry) -> String? {
        guard let id = e.extID, let link = e.extLink else { return nil }
        return "ext:\(id):\(link)"
    }

    private func extRecord(_ e: SavedEntry, at: Double) -> SyncFavorite? {
        guard let id = e.extID, let link = e.extLink else { return nil }
        let adult = e.extCategory == "hentai" || e.extCategory == "jav"
        return SyncFavorite(at: at, t: e.extName ?? "", p: e.extImage?.absoluteString, n: adult ? true : nil,
                            e: String(id), l: link, c: e.extCategory)
    }

    private func favRecord(_ item: MediaItem, at: Double) -> SyncFavorite? {
        guard let model, let config = model.sources.first(where: { $0.id == item.sourceID }),
              config.kind == .jellyfin || config.kind == .xtream, item.kind != .episode else { return nil }
        return SyncFavorite(at: at, t: item.title, p: item.posterURL?.absoluteString,
                            n: model.section(of: item)?.isAdult == true ? true : nil,
                            sid: config.id.uuidString, k: item.kind.rawValue, r: item.remoteID,
                            x: config.kind == .xtream ? item.containerExtension : nil, cat: item.categoryID)
    }

    private func progressRecord(key: String, item: MediaItem, url: URL, title: String, subtitle: String?,
                                headers: [String: String], anime: AnimeRef?, position: Double, duration: Double,
                                at: Double) -> SyncProgress? {
        var r = SyncProgress(at: at, pos: Self.round1(position), dur: Self.round1(duration), t: title, s: subtitle,
                             p: item.posterURL?.absoluteString,
                             a: anime.map { SyncAnime(series: $0.series, episode: Double($0.episode)) })
        if item.sourceID == extensionSourceID {
            guard key.hasPrefix("ext:") else { return nil }
            r.u = url.absoluteString
            r.h = headers.isEmpty ? nil : headers
            r.sr = item.remoteID.isEmpty ? nil : item.remoteID
            r.st = item.title
            r.sp = item.posterURL?.absoluteString
            return r
        }
        guard let config = model?.sources.first(where: { $0.id == item.sourceID }),
              config.kind == .jellyfin || config.kind == .xtream else { return nil }
        let ext = url.pathExtension.isEmpty ? nil : url.pathExtension
        r.sid = config.id.uuidString
        r.cat = item.categoryID
        r.ty = url.path.contains("/Audio/") ? "Audio" : nil
        if key == item.id, item.kind == .movie {
            r.k = "movie"
            r.r = item.remoteID
            if config.kind == .xtream { r.x = item.containerExtension ?? ext }
        } else if key.hasPrefix(item.id + ":ep:") {
            r.k = "episode"
            r.r = String(key.dropFirst(item.id.count + 4))
            r.sr = item.remoteID
            r.st = item.title
            r.sp = item.posterURL?.absoluteString
            if config.kind == .xtream { r.x = ext }
        } else {
            return nil
        }
        return r
    }

    private func record(_ e: ProgressEntry) -> SyncProgress? {
        progressRecord(key: e.key, item: e.item, url: e.url, title: e.title, subtitle: e.subtitle, headers: e.headers ?? [:],
                       anime: e.anime, position: e.position, duration: e.duration,
                       at: (e.updatedAt.timeIntervalSince1970 * 1000 + skew).rounded())
    }

    /// Da registro a lo que este iPhone ya tenía antes de sincronizar.
    private func seed() {
        guard let model else { return }
        for e in model.progress where journal.p[e.key] == nil {
            if let r = record(e) { journal.p[e.key] = r }
        }
        // Favoritos sin fecha: muy antiguos, así que si el otro equipo los quitó, se quitan también aquí.
        for item in model.favorites where journal.f[item.id] == nil {
            if let r = favRecord(item, at: 1) { journal.f[item.id] = r }
        }
        for entry in model.extFavorites {
            guard let key = Self.extKey(entry), journal.f[key] == nil, let r = extRecord(entry, at: 1) else { continue }
            journal.f[key] = r
        }
        // Lo apuntado con el reloj adelantado (antes de conocer la hora del servidor) no puede ganar a lo que venga después.
        let t = now
        for (k, r) in journal.p where r.at > t { journal.p[k]?.at = t }
        for (k, r) in journal.f where r.at > t { journal.f[k]?.at = t }
        saveJournal()
    }

    // MARK: Unir

    private func itemID(_ c: SourceConfig, _ kind: MediaKind, _ rid: String) -> String {
        c.kind == .jellyfin ? "\(c.id.uuidString):jf:\(rid)" : "\(c.id.uuidString):\(kind.rawValue):\(rid)"
    }

    /// Diario (fuentes con id local) → documento neutro.
    private func neutral(_ srcOf: [String: String]) -> SyncDoc {
        var out = SyncDoc()
        out.al = journal.al
        for (key, r) in journal.p {
            if key.hasPrefix("ext:") { Self.put(&out.p, key, r); continue }
            guard let sid = r.sid, let src = srcOf[sid], let id = r.r, let k = r.k else { continue }
            var n = r
            n.sid = nil
            n.src = src
            Self.put(&out.p, k == "episode" ? "\(src)|ep|\(id)" : "\(src)|\(k)|\(id)", n)
        }
        for (key, f) in journal.f {
            if key.hasPrefix("ext:") { Self.put(&out.f, key, f); continue }
            guard let sid = f.sid, let src = srcOf[sid], let id = f.r, let k = f.k else { continue }
            var n = f
            n.sid = nil
            n.src = src
            Self.put(&out.f, "\(src)|\(k)|\(id)", n)
        }
        return out
    }

    private static func put<T: SyncRecord>(_ m: inout [String: T], _ k: String, _ v: T) {
        if let cur = m[k], cur.at >= v.at { return }
        m[k] = v
    }

    private static func pick<T: SyncRecord>(_ mine: [String: T], _ theirs: [String: T]) -> [String: T] {
        var out = theirs
        for (k, v) in mine where out[k].map({ v.at >= $0.at }) ?? true { out[k] = v }
        return out
    }

    private func prune(_ d: SyncDoc, maxProgress: Int) -> SyncDoc {
        let cut = now - 60 * 86_400_000
        var out = SyncDoc()
        let p = d.p.filter { !($0.value.gone == true && $0.value.at < cut) }.sorted { $0.value.at > $1.value.at }.prefix(maxProgress)
        out.p = Dictionary(uniqueKeysWithValues: p.map { ($0.key, $0.value) })
        out.f = d.f.filter { !($0.value.gone == true && $0.value.at < cut) }
        out.al = d.al
        return out
    }

    private static func parse(_ data: String?) throws -> SyncDoc {
        guard let data, !data.isEmpty else { return SyncDoc() }
        guard let doc = try? JSONDecoder().decode(SyncDoc.self, from: Data(data.utf8)) else { throw SyncError.damaged }
        guard doc.v == 1 else { throw SyncError.version }
        return doc
    }

    // MARK: Sincronizar

    /// Sube lo de este iPhone y trae lo del PC.
    func syncNow(manual: Bool = false) async {
        guard enabled || manual, let model, let home, let hub = model.provider(for: home) as? JellyfinSource else { return }
        if running { again = true; return }
        running = true
        busy = true
        defer {
            running = false
            busy = false
            if again { again = false; schedule(after: 1) }
        }
        do {
            // Cada fuente en su forma neutra (Jellyfin: el id del usuario; Xtream: el usuario).
            var srcOf: [String: String] = [:]
            var local: [String: SourceConfig] = [:]
            for c in model.sources {
                var key: String?
                if c.kind == .xtream, !c.username.isEmpty { key = "xt:\(c.username)" }
                if c.kind == .jellyfin, let jf = model.provider(for: c) as? JellyfinSource, let uid = try? await jf.syncUserID() {
                    key = "jf:\(uid)"
                }
                guard let key else { continue }
                srcOf[c.id.uuidString] = key
                if local[key] == nil { local[key] = c }
            }
            let data = try await hub.loadSyncData()
            if let d = hub.serverDate {
                let s = (d.timeIntervalSince1970 - Date().timeIntervalSince1970) * 1000
                if abs(s - skew) > 3000 {
                    skew = s
                    UserDefaults.standard.set(s, forKey: "sync.skew")
                }
            }
            let theirs = try Self.parse(data)
            seed()
            // Una sesión de AniList de antes de sincronizarla cuenta como muy antigua.
            if journal.al == nil, let t = AniList.shared.syncToken, !t.isEmpty { journal.al = SyncToken(t: t, at: 1); saveJournal() }
            let mine = neutral(srcOf)
            var merged = SyncDoc()
            merged.p = Self.pick(mine.p, theirs.p)
            merged.f = Self.pick(mine.f, theirs.f)
            merged.al = [mine.al, theirs.al].compactMap { $0 }.max { $0.at < $1.at }
            merged = prune(merged, maxProgress: 300)
            if merged.p != theirs.p || merged.f != theirs.f || merged.al != theirs.al {
                let json = try JSONEncoder().encode(merged)
                try await hub.saveSyncData(String(decoding: json, as: UTF8.self))
            }
            await apply(merged, local: local)
            // Sesión de AniList: la más nueva de los dos equipos es la que vale aquí.
            if let al = merged.al, al.at >= (journal.al?.at ?? 0) {
                if journal.al != al { journal.al = al; saveJournal() }
                await AniList.shared.adoptSynced(token: al.t)
            }
            // Ningún equipo tiene sesión: se toma la del plugin Ani-Sync de Jellyfin, si la hay.
            if !AniList.shared.loggedIn, merged.al?.t.isEmpty ?? true {
                await adoptPluginToken(hub)
            } else {
                aniListNote = nil
            }
            lastSync = .now
            UserDefaults.standard.set(lastSync, forKey: "sync.last")
            lastError = nil
        } catch {
            if let e = error as? SourceError, case .unauthorized = e { hub.resetSession() }
            lastError = error.localizedDescription
        }
    }

    private func adoptPluginToken(_ hub: JellyfinSource) async {
        do {
            guard let t = try await hub.aniSyncToken(), !AniList.shared.isRejected(t) else {
                aniListNote = "Ni el PC ni el plugin Ani-Sync de Jellyfin tienen una sesión de AniList para este usuario. Inicie sesión aquí o en el PC."
                return
            }
            await AniList.shared.save(token: t)   // también la lleva al PC
            aniListNote = nil
        } catch SourceError.http(let code) where code == 404 {
            aniListNote = "El plugin Ani-Sync no está en su Jellyfin y el PC aún no ha iniciado sesión en AniList."
        } catch SourceError.http(let code) where code == 403 {
            aniListNote = "Su usuario de Jellyfin no es administrador, así que no se puede leer la sesión del plugin Ani-Sync. Inicie sesión aquí o en el PC."
        } catch {
            aniListNote = "No se pudo leer la sesión de Jellyfin: \(error.localizedDescription)"
        }
    }

    /// Clave de este iPhone para un registro neutro (o nada si aquí no está esa fuente).
    private func localKey(_ nk: String, src: String?, k: String?, r: String?, sr: String?,
                          local: [String: SourceConfig], fav: Bool) -> String? {
        if nk.hasPrefix("ext:") { return nk }
        guard let src, let c = local[src], let k, let r else { return nil }
        if fav {
            guard let kind = MediaKind(rawValue: k), kind != .episode else { return nil }
            return itemID(c, kind, r)
        }
        if k == "movie" { return itemID(c, .movie, r) }
        if k == "episode", let sr { return "\(itemID(c, .series, sr)):ep:\(r)" }
        return nil
    }

    /// Enlace de reproducción con la sesión o la contraseña de este iPhone.
    private func playURL(_ c: SourceConfig, kind: MediaKind, id: String, ext: String?, type: String?) async -> URL? {
        let p = model?.provider(for: c)
        if let jf = p as? JellyfinSource {
            _ = try? await jf.syncUserID()
            return jf.streamURL(id: id, type: type ?? "Video")
        }
        if let xt = p as? XtreamSource { return xt.streamURL(kind: kind, id: id, ext: ext) }
        return nil
    }

    private func image(_ c: SourceConfig?, _ s: String?) -> URL? {
        if let c, let jf = model?.provider(for: c) as? JellyfinSource { return jf.rebase(s) }
        return s.flatMap(URL.init(string:))
    }

    private func entry(_ nk: String, _ r: SyncProgress, key: String, local: [String: SourceConfig]) async -> ProgressEntry? {
        let updated = Date(timeIntervalSince1970: (r.at - skew) / 1000)
        let anime = r.a.map { AnimeRef(series: $0.series, episode: Int($0.episode)) }
        if nk.hasPrefix("ext:") {
            guard let u = r.u, let url = URL(string: u) else { return nil }
            let extID = nk.dropFirst(4).prefix { $0 != ":" }
            let link = r.sr ?? ""
            let item = MediaItem(id: "ext:\(extID):\(link)", sourceID: extensionSourceID, remoteID: link, kind: .episode,
                                 title: r.st ?? r.t, posterURL: (r.sp ?? r.p).flatMap(URL.init(string:)))
            return ProgressEntry(key: key, item: item, url: url, title: r.t, subtitle: r.s, position: r.pos, duration: r.dur,
                                 updatedAt: updated, headers: r.h, anime: anime)
        }
        guard let src = r.src, let c = local[src], let id = r.r else { return nil }
        let episode = r.k == "episode"
        guard let url = await playURL(c, kind: episode ? .episode : .movie, id: id, ext: r.x, type: r.ty) else { return nil }
        let item: MediaItem
        if episode {
            guard let sr = r.sr else { return nil }
            item = MediaItem(id: itemID(c, .series, sr), sourceID: c.id, remoteID: sr, kind: .series, title: r.st ?? r.t,
                             posterURL: image(c, r.sp ?? r.p), categoryID: r.cat)
        } else {
            item = MediaItem(id: itemID(c, .movie, id), sourceID: c.id, remoteID: id, kind: .movie, title: r.t,
                             posterURL: image(c, r.p), categoryID: r.cat, containerExtension: c.kind == .jellyfin ? "m3u8" : r.x,
                             streamURL: url)
        }
        return ProgressEntry(key: key, item: item, url: url, title: r.t, subtitle: r.s, position: r.pos, duration: r.dur,
                             updatedAt: updated, anime: anime)
    }

    /// Aplica lo que viene del PC (solo lo que sea más nuevo que lo de aquí).
    private func apply(_ doc: SyncDoc, local: [String: SourceConfig]) async {
        guard let model else { return }
        // Primero lo que tarda (enlaces con la sesión de este iPhone); luego todo de golpe.
        var ps: [(key: String, rec: SyncProgress, entry: ProgressEntry?)] = []
        for (nk, r) in doc.p {
            guard let key = localKey(nk, src: r.src, k: r.k, r: r.r, sr: r.sr, local: local, fav: false) else { continue }
            if let cur = journal.p[key], cur.at >= r.at { continue }
            var rec = r
            if !nk.hasPrefix("ext:") {
                rec.sid = r.src.flatMap { local[$0] }?.id.uuidString
                rec.src = nil
            }
            if r.gone == true || r.finished { ps.append((key, rec, nil)); continue }
            guard let e = await entry(nk, r, key: key, local: local) else { continue }
            ps.append((key, rec, e))
        }
        var fs: [(key: String, rec: SyncFavorite, media: MediaItem?, ext: SavedEntry?)] = []
        for (nk, f) in doc.f {
            guard let key = localKey(nk, src: f.src, k: f.k, r: f.r, sr: nil, local: local, fav: true) else { continue }
            if let cur = journal.f[key], cur.at >= f.at { continue }
            if nk.hasPrefix("ext:") {
                guard let e = f.e, let id = Int(e), let link = f.l else { continue }
                if f.gone == true { fs.append((key, f, nil, nil)); continue }
                let cat = f.c ?? (f.n == true ? "hentai" : "anime")
                fs.append((key, f, nil, SavedEntry(kind: .ext, extID: id, extLink: link, extName: f.t,
                                                   extImage: f.p.flatMap(URL.init(string:)), extCategory: cat)))
                continue
            }
            guard let src = f.src, let c = local[src], let k = f.k, let kind = MediaKind(rawValue: k), let rid = f.r else { continue }
            var rec = f
            rec.sid = c.id.uuidString
            rec.src = nil
            if f.gone == true { fs.append((key, rec, nil, nil)); continue }
            var stream: URL?
            if kind != .series { stream = await playURL(c, kind: kind, id: rid, ext: f.x, type: nil) }
            let item = MediaItem(id: key, sourceID: c.id, remoteID: rid, kind: kind, title: f.t, posterURL: image(c, f.p),
                                 categoryID: f.cat, containerExtension: c.kind == .jellyfin ? "m3u8" : f.x, streamURL: stream)
            fs.append((key, rec, item, nil))
        }
        guard !ps.isEmpty || !fs.isEmpty else { return }

        var progress = model.progress
        for c in ps {
            if let cur = journal.p[c.key], cur.at >= c.rec.at { continue }   // cambió aquí mientras tanto
            progress.removeAll { $0.key == c.key }
            if let e = c.entry { progress.append(e) }
            journal.p[c.key] = c.rec
        }
        progress.sort { $0.updatedAt > $1.updatedAt }
        if progress.count > 40 { progress.removeLast(progress.count - 40) }
        if progress != model.progress { model.progress = progress }

        var favorites = model.favorites
        var extFavorites = model.extFavorites
        for c in fs {
            if let cur = journal.f[c.key], cur.at >= c.rec.at { continue }
            if c.rec.gone == true {
                favorites.removeAll { $0.id == c.key }
                if let e = c.rec.e, let l = c.rec.l { extFavorites.removeAll { $0.id == "e:\(e):\(l)" } }
            } else if let m = c.media {
                if !favorites.contains(where: { $0.id == m.id }) { favorites.insert(m, at: 0) }
            } else if let x = c.ext {
                if !extFavorites.contains(where: { $0.id == x.id }) { extFavorites.insert(x, at: 0) }
            }
            journal.f[c.key] = c.rec
        }
        if favorites != model.favorites { model.favorites = favorites }
        if extFavorites != model.extFavorites { model.extFavorites = extFavorites }
        journal = prune(journal, maxProgress: 500)
        saveJournal()
    }

    // MARK: Cuándo

    /// En unos segundos (p. ej. al cerrar el reproductor).
    func soon() { schedule(after: 3) }

    /// Al volver a la app.
    func wake() {
        if let lastSync, Date().timeIntervalSince(lastSync) < 20 { return }
        Task { await syncNow() }
    }

    /// Al salir de la app: si hay algo pendiente, se sube ya (iOS da unos segundos).
    func flush() {
        guard timer != nil else { return }
        timer?.cancel()
        timer = nil
        let app = UIApplication.shared
        let box = BackgroundTaskBox()
        box.id = app.beginBackgroundTask(withName: "Just-Play sync") {
            app.endBackgroundTask(box.id)
            box.id = .invalid
        }
        Task {
            await syncNow()
            if box.id != .invalid {
                app.endBackgroundTask(box.id)
                box.id = .invalid
            }
        }
    }

    /// Sincroniza dentro de `seconds`. Lo de «Continuar viendo» espera a que se deje de ver un rato (`long`).
    private func schedule(after seconds: Double, long: Bool = false) {
        guard enabled, model != nil else { return }
        let when = Date().addingTimeInterval(seconds)
        if timer != nil {
            if !(long && dueLong) && due <= when { return }
            timer?.cancel()
        }
        due = when
        dueLong = long
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.timer = nil
            await self.syncNow()
        }
    }
}

// MARK: - Ajustes

struct SyncSettingsSection: View {
    var body: some View {
        @Bindable var sync = SyncCenter.shared
        Section {
            if let home = sync.home {
                Toggle("Sincronizar con el PC", isOn: $sync.enabled)
                LabeledContent("Jellyfin", value: home.name)
                LabeledContent("Última vez", value: sync.statusText)
                Button {
                    Task { await sync.syncNow(manual: true) }
                } label: {
                    HStack {
                        Label("Sincronizar ahora", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        if sync.busy { ProgressView() }
                    }
                }
                .disabled(sync.busy)
            } else {
                Text("Añada su Jellyfin en «Fuentes» para sincronizar con el PC.").foregroundStyle(.secondary)
            }
        } header: {
            Text("Sincronización")
        } footer: {
            Text("«Continuar viendo» y «Mi lista» (Jellyfin, Xtream y fuentes integradas) se guardan en su Jellyfin y se comparten con Just-Play del PC. Use el mismo usuario de Jellyfin en los dos. Fuera de casa hace falta Tailscale.")
        }
    }
}
