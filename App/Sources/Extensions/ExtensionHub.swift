import Foundation
import SwiftUI

/// Una extensión integrada (carpeta `extensions/` del repo, copiada dentro de la app).
struct ExtensionInfo: Identifiable, Hashable {
    /// `manga` = hentai manga (+18); `mangaGeneral` = manga normal de JustGet (sin +18).
    enum Category: String, CaseIterable { case anime, hentai, jav, manga, mangaGeneral }

    let id: Int
    let name: String
    let lang: String
    let baseUrl: String
    let iconUrl: URL?
    let isNsfw: Bool
    let isAnime: Bool
    let category: Category
    let version: String
    let code: String

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct ExtItem: Identifiable, Hashable {
    var id: String { link }
    let name: String
    let imageUrl: URL?
    let link: String
}

struct ExtChapter: Identifiable, Hashable {
    var id: String { url }
    let name: String
    let url: String
    let scanlator: String?
}

struct ExtDetail {
    var name: String
    var imageUrl: URL?
    var description: String
    var genres: [String]
    var author: String?
    var chapters: [ExtChapter]
}

struct ExtVideo: Identifiable, Hashable {
    var id: String { url + quality }
    let url: String
    let quality: String
    let headers: [String: String]
}

/// Página de un capítulo de manga. Con `lazy`, `url` es la página HTML de la fuente y la imagen
/// se pide a `getImageUrl` de la extensión al llegar a ella (ver `ExtensionHub.image`).
struct ExtPage: Sendable {
    let url: URL
    let headers: [String: String]
    let lazy: Bool
}

/// Navegación hacia las pantallas de extensiones.
enum ExtRoute: Hashable {
    case source(ExtensionInfo)
    case detail(ExtensionInfo, ExtItem)
}

@MainActor
@Observable
final class ExtensionHub {
    static let shared = ExtensionHub()

    private(set) var builtins: [ExtensionInfo] = []
    @ObservationIgnored private var runtime = ""
    @ObservationIgnored private var engines: [Int: JSExtensionEngine] = [:]
    @ObservationIgnored private var imageHeaders: [Int: [String: String]] = [:]

    private init() { load() }

    func extensions(in category: ExtensionInfo.Category) -> [ExtensionInfo] {
        builtins.filter { $0.category == category }
    }

    /// Vuelve a leer las extensiones descargadas (tras sincronizar el repo privado).
    func reload() {
        engines = [:]
        imageHeaders = [:]
        load()
    }

    private func load() {
        // El entorno (Client, Document…) viene con la app; las fuentes, del repo privado.
        if let r = Bundle.main.url(forResource: "_runtime", withExtension: "js", subdirectory: "runtime") {
            runtime = (try? String(contentsOf: r, encoding: .utf8)) ?? ""
        }
        let root = PrivateRepo.folder
        let read = { (name: String) in (try? String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)) ?? "" }
        let shared = read("_shared.js")
        var list: [ExtensionInfo] = []
        for folder in ["anime", "jav", "manga"] {
            let dir = root.appendingPathComponent(folder)
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".js") }.sorted()
            for file in files {
                guard let code = try? String(contentsOf: dir.appendingPathComponent(file), encoding: .utf8),
                      let meta = Self.sources(in: code) else { continue }
                // MangaDex ya está en la app (nativo, con listas y login): no se duplica con la del repo.
                if (meta["id"] as? Int) == 720100 { continue }
                let nsfw = meta["isNsfw"] as? Bool ?? false
                let anime = (meta["itemType"] as? Int) == 1
                let category: ExtensionInfo.Category = folder == "manga" ? (nsfw ? .manga : .mangaGeneral) : folder == "jav" ? .jav : (nsfw ? .hentai : .anime)
                list.append(ExtensionInfo(
                    id: meta["id"] as? Int ?? file.hashValue,
                    name: meta["name"] as? String ?? file,
                    lang: meta["lang"] as? String ?? "",
                    baseUrl: meta["baseUrl"] as? String ?? "",
                    iconUrl: (meta["iconUrl"] as? String).flatMap(URL.init(string:)),
                    isNsfw: nsfw, isAnime: anime, category: category,
                    version: meta["version"] as? String ?? "1.0.0",
                    code: shared + "\n" + code))
            }
        }
        // Las instaladas de otros repositorios de Mangayomi (sin el _shared.js de JustGet).
        let have = Set(list.map(\.id))
        for x in ExternalRepos.shared.installed where !have.contains(x.id) {
            guard let code = ExternalRepos.shared.code(for: x.id) else { continue }
            let nsfw = x.isNsfw ?? false
            let category: ExtensionInfo.Category = x.isAnime ? (nsfw ? .hentai : .anime) : (nsfw ? .manga : .mangaGeneral)
            list.append(ExtensionInfo(id: x.id, name: x.name, lang: x.lang, baseUrl: x.baseUrl,
                                      iconUrl: x.iconUrl.flatMap(URL.init(string:)), isNsfw: nsfw, isAnime: x.isAnime,
                                      category: category, version: x.version, code: code))
        }
        builtins = list
    }

    // MARK: - Filtro obligatorio (vive en la app, no en las fuentes)

    /// Nada de contenido sexual con menores, venga de la fuente que venga.
    nonisolated static func blocked(_ texts: String?...) -> Bool {
        let pattern = #"loli|shota|toddler|child|kodomo|\bniñ[oa]s?\b|\binfantil\b|\bkids?\b"#
        return texts.contains { t in
            guard let t, !t.isEmpty else { return false }
            return t.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }

    private static func sources(in code: String) -> [String: Any]? {
        guard let r = code.range(of: #"const mangayomiSources = (\[[\s\S]*?\]);"#, options: .regularExpression) else { return nil }
        let json = code[r].replacingOccurrences(of: "const mangayomiSources = ", with: "").dropLast()
        guard let data = String(json).data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return arr.first
    }

    private func engine(_ e: ExtensionInfo) throws -> JSExtensionEngine {
        if let ok = engines[e.id] { return ok }
        let made = try JSExtensionEngine(info: e, runtime: runtime)
        engines[e.id] = made
        return made
    }

    // MARK: - API

    func page(_ e: ExtensionInfo, mode: String, query: String = "", page: Int) async throws -> (items: [ExtItem], more: Bool) {
        let eng = try engine(e)
        let raw: Any
        switch mode {
        case "latest": raw = try await eng.call("getLatestUpdates", [page])
        case "search": raw = try await eng.call("search", [query, page, [Any]()])
        default: raw = try await eng.call("getPopular", [page])
        }
        guard let d = raw as? [String: Any] else { throw JSExtensionEngine.Failure.badResult }
        let items = (d["list"] as? [[String: Any]] ?? []).compactMap { m -> ExtItem? in
            guard let link = m["link"] as? String else { return nil }
            let name = m["name"] as? String ?? ""
            if Self.blocked(name, link) { return nil }
            return ExtItem(name: name, imageUrl: (m["imageUrl"] as? String).flatMap(URL.init(string:)), link: link)
        }
        return (items, d["hasNextPage"] as? Bool ?? false)
    }

    func detail(_ e: ExtensionInfo, link: String) async throws -> ExtDetail {
        guard let d = try await engine(e).call("getDetail", [link]) as? [String: Any] else { throw JSExtensionEngine.Failure.badResult }
        let list = (d["episodes"] as? [[String: Any]]) ?? (d["chapters"] as? [[String: Any]]) ?? []
        let genres = d["genre"] as? [String] ?? []
        if Self.blocked(d["name"] as? String, d["title"] as? String, d["description"] as? String, genres.joined(separator: " "), link) {
            throw JSExtensionEngine.Failure.blocked
        }
        return ExtDetail(
            name: (d["name"] as? String) ?? (d["title"] as? String) ?? "",
            imageUrl: (d["imageUrl"] as? String).flatMap(URL.init(string:)),
            description: d["description"] as? String ?? "",
            genres: d["genre"] as? [String] ?? [],
            author: d["author"] as? String,
            chapters: list.compactMap { c in
                guard let url = c["url"] as? String else { return nil }
                return ExtChapter(name: c["name"] as? String ?? url, url: url, scanlator: c["scanlator"] as? String)
            })
    }

    func videos(_ e: ExtensionInfo, url: String) async throws -> [ExtVideo] {
        let raw = try await engine(e).call("getVideoList", [url]) as? [[String: Any]] ?? []
        return raw.compactMap { v in
            guard let u = v["url"] as? String else { return nil }
            return ExtVideo(url: u, quality: v["quality"] as? String ?? "Vídeo", headers: v["headers"] as? [String: String] ?? [:])
        }
    }

    func pages(_ e: ExtensionInfo, url: String) async throws -> [ExtPage] {
        let raw = try await engine(e).call("getPageList", [url]) as? [Any] ?? []
        return raw.compactMap(Self.extPage)
    }

    private static func extPage(_ p: Any) -> ExtPage? {
        if let s = p as? String, let u = URL(string: s) { return ExtPage(url: u, headers: [:], lazy: false) }
        if let m = p as? [String: Any], let s = m["url"] as? String, let u = URL(string: s) {
            return ExtPage(url: u, headers: m["headers"] as? [String: String] ?? [:], lazy: m["lazy"] as? Bool ?? false)
        }
        return nil
    }

    /// La imagen de una página: las perezosas se piden ahora a la extensión; las demás ya lo son.
    func image(_ e: ExtensionInfo, for p: ExtPage) async throws -> ExtPage {
        guard p.lazy else { return p }
        let raw = try await engine(e).call("getImageUrl", [p.url.absoluteString])
        guard let r = Self.extPage(raw), !r.lazy else { throw JSExtensionEngine.Failure.badResult }
        return ExtPage(url: r.url, headers: r.headers.isEmpty ? p.headers : r.headers, lazy: false)
    }

    /// Todas las imágenes del capítulo, ya resueltas (para descargarlo entero como .cbz).
    func resolvedPages(_ e: ExtensionInfo, url: String) async throws -> [(URL, [String: String])] {
        var out: [(URL, [String: String])] = []
        for p in try await pages(e, url: url) {
            let r = try await image(e, for: p)
            out.append((r.url, r.headers))
        }
        return out
    }

    /// Cabeceras para las portadas, si la extensión define getHeaders (algunas piden Referer).
    func headers(for e: ExtensionInfo) async -> [String: String] {
        if let h = imageHeaders[e.id] { return h }
        guard e.code.contains("getHeaders(") else { imageHeaders[e.id] = [:]; return [:] }
        let h = ((try? await engine(e).call("getHeaders", [e.baseUrl])) as? [String: String]) ?? [:]
        imageHeaders[e.id] = h
        return h
    }
}
