import Foundation

/// Tipos de fuente soportados. Cada uno se implementa como un `MediaSource`.
enum SourceKind: String, Codable, CaseIterable, Identifiable {
    case xtream, m3u, jellyfin, stremio, webdav, putio, torbox

    var id: String { rawValue }

    var title: String {
        switch self {
        case .xtream: "Xtream Codes"
        case .m3u: "M3U Playlist"
        case .jellyfin: "Jellyfin"
        case .stremio: "Stremio Addon"
        case .webdav: "WebDAV"
        case .putio: "Put.io"
        case .torbox: "TorBox"
        }
    }

    var subtitle: String {
        switch self {
        case .xtream: "Usa credenciales de la API Xtream Codes."
        case .m3u: "Usa la URL de una lista M3U."
        case .jellyfin: "Su servidor Jellyfin: bibliotecas y listas (p. ej. la de MeTube)."
        case .stremio: "Pega la URL del manifest de un add-on de Stremio."
        case .webdav: "Conecta un servidor WebDAV."
        case .putio: "Su usuario y contraseña de Put.io (por WebDAV)."
        case .torbox: "Su correo y contraseña de TorBox (por WebDAV)."
        }
    }

    var icon: String {
        switch self {
        case .xtream: "person.3.fill"
        case .m3u: "link"
        case .jellyfin: "server.rack"
        case .stremio: "film.stack"
        case .webdav: "externaldrive.connected.to.line.below"
        case .putio: "cloud.fill"
        case .torbox: "shippingbox.fill"
        }
    }

    /// Las que ya funcionan. El resto aparece como "Pronto" en el selector.
    var isAvailable: Bool {
        true
    }

    var needsCredentials: Bool { self == .xtream || self == .jellyfin || self == .webdav || self == .putio || self == .torbox }
}

struct SourceConfig: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var kind: SourceKind
    var name: String
    var serverURL: String
    var username: String = ""
    /// Ajustes propios de cada tipo de fuente (p. ej. "userAgent", "liveFormat").
    var extra: [String: String] = [:]

    var passwordKey: String { "source.\(id.uuidString).password" }

    var displayHost: String {
        URL(string: serverURL.hasPrefix("http") ? serverURL : "http://\(serverURL)")?.host ?? serverURL
    }
}

enum SourceError: LocalizedError {
    case invalidURL
    case http(Int)
    case unauthorized
    case badResponse
    case notSupported

    var errorDescription: String? {
        switch self {
        case .invalidURL: "La dirección del servidor no es válida."
        case .http(let code): "El servidor respondió con un error (\(code))."
        case .unauthorized: "Usuario o contraseña incorrectos, o la cuenta está vencida."
        case .badResponse: "El servidor respondió algo que no se pudo leer."
        case .notSupported: "Esta fuente todavía no está disponible."
        }
    }
}
