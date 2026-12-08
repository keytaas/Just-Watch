import Foundation

/// Contrato que cumple cualquier fuente (Xtream, M3U, Stremio, WebDAV…).
/// Para agregar una fuente nueva: implementar este protocolo y registrarla en `SourceFactory`.
protocol MediaSource: AnyObject {
    var config: SourceConfig { get }

    /// Comprueba la conexión/credenciales. Devuelve datos de la cuenta si la fuente los tiene.
    func validate() async throws -> AccountInfo?

    /// Categorías de un tipo (en vivo, películas, series).
    func categories(kind: MediaKind) async throws -> [MediaCategory]

    /// Elementos de una categoría.
    func items(in category: MediaCategory) async throws -> [MediaItem]

    /// Información ampliada (sinopsis, reparto, temporadas y episodios…).
    func detail(for item: MediaItem) async throws -> MediaDetail

    /// Búsqueda por título.
    func search(_ query: String) async throws -> [MediaItem]

    /// Cabeceras que necesita el reproductor (p. ej. usuario y contraseña de WebDAV).
    func playbackHeaders(for item: MediaItem) -> [String: String]
}

extension MediaSource {
    func playbackHeaders(for item: MediaItem) -> [String: String] { [:] }
}

enum SourceFactory {
    static func make(_ config: SourceConfig, password: String?) throws -> MediaSource {
        switch config.kind {
        case .xtream:
            return try XtreamSource(config: config, password: password ?? "")
        case .m3u:
            return try M3USource(config: config)
        case .jellyfin:
            return try JellyfinSource(config: config, password: password ?? "")
        case .stremio:
            return try StremioSource(config: config)
        case .webdav, .putio, .torbox:
            return try WebDAVSource(config: config, password: password ?? "")
        }
    }
}

/// Ayudas para leer JSON "flojo" (números que vienen como texto, campos nulos, etc.).
enum J {
    static func str(_ v: Any?) -> String? {
        switch v {
        case let s as String:
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : t
        case let n as NSNumber:
            return n.stringValue
        default:
            return nil
        }
    }

    static func int(_ v: Any?) -> Int? {
        if let n = v as? NSNumber { return n.intValue }
        if let s = str(v) { return Int(s) ?? Double(s).map { Int($0) } }
        return nil
    }

    static func double(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = str(v) { return Double(s.replacingOccurrences(of: ",", with: ".")) }
        return nil
    }

    static func url(_ v: Any?) -> URL? {
        guard let s = str(v), s.lowercased().hasPrefix("http") else { return nil }
        if let u = URL(string: s) { return u }
        return s.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
    }

    static func dict(_ v: Any?) -> [String: Any]? { v as? [String: Any] }

    static func array(_ v: Any?) -> [[String: Any]] {
        if let a = v as? [[String: Any]] { return a }
        if let a = v as? [Any] { return a.compactMap { $0 as? [String: Any] } }
        return []
    }

    static func firstURL(_ v: Any?) -> URL? {
        if let a = v as? [Any] { return a.lazy.compactMap { url($0) }.first }
        return url(v)
    }
}
