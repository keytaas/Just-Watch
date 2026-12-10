import Foundation

enum MediaKind: String, Codable, Hashable, CaseIterable {
    case live, movie, series, episode

    var label: String {
        switch self {
        case .live: "En vivo"
        case .movie: "Películas"
        case .series: "Series"
        case .episode: "Episodios"
        }
    }

    var icon: String {
        switch self {
        case .live: "dot.radiowaves.left.and.right"
        case .movie: "film.fill"
        case .series: "tv.fill"
        case .episode: "play.rectangle.fill"
        }
    }
}

/// Un elemento del catálogo (canal, película o serie), independiente de la fuente.
struct MediaItem: Identifiable, Hashable, Codable {
    var id: String
    var sourceID: UUID
    var remoteID: String
    var kind: MediaKind
    var title: String
    var posterURL: URL?
    var backdropURL: URL?
    var categoryID: String?
    var rating: Double?
    var year: String?
    var plot: String?
    var containerExtension: String?
    var streamURL: URL?

    /// Clave de la categoría dentro de su fuente, para saber a qué sección pertenece.
    var categoryKey: String? {
        guard let categoryID else { return nil }
        return MediaCategory.makeID(sourceID: sourceID, kind: kind, remoteID: categoryID)
    }
}

struct MediaCategory: Identifiable, Hashable, Codable {
    var id: String
    var sourceID: UUID
    var remoteID: String
    var kind: MediaKind
    var name: String

    init(sourceID: UUID, remoteID: String, kind: MediaKind, name: String) {
        self.id = Self.makeID(sourceID: sourceID, kind: kind, remoteID: remoteID)
        self.sourceID = sourceID
        self.remoteID = remoteID
        self.kind = kind
        self.name = name
    }

    static func makeID(sourceID: UUID, kind: MediaKind, remoteID: String) -> String {
        "\(sourceID.uuidString):\(kind.rawValue):\(remoteID)"
    }
}

struct Episode: Identifiable, Hashable {
    var id: String
    var season: Int
    var number: Int
    var title: String
    var plot: String?
    var stillURL: URL?
    var duration: String?
    var containerExtension: String?
    var streamURL: URL?
}

struct MediaDetail {
    var item: MediaItem
    var genres: String? = nil
    var cast: String? = nil
    var director: String? = nil
    var releaseDate: String? = nil
    var duration: String? = nil
    var trailer: String? = nil
    var seasons: [Int: [Episode]] = [:]
}

struct AccountInfo {
    var status: String?
    var expiresAt: Date?
    var activeConnections: Int?
    var maxConnections: Int?
}

/// Lo que se le pasa al reproductor.
struct PlaybackRequest: Identifiable, Hashable {
    var id: String { key }
    var key: String
    var url: URL
    var title: String
    var subtitle: String?
    var item: MediaItem
    var startAt: Double = 0
    /// Cabeceras HTTP que pide el servidor (Referer, etc.), p. ej. vídeos de extensiones.
    var headers: [String: String] = [:]
    /// Para AniList: serie y número de episodio (solo anime).
    var anime: AnimeRef? = nil
    /// Cómo pedir el episodio siguiente (lo pone la ficha). El reproductor lo usa al acabar o con «Siguiente episodio».
    var next: NextUp? = nil

    var isLive: Bool { item.kind == .live }
    var fileExtension: String { url.pathExtension.lowercased() }
}

struct AnimeRef: Hashable, Codable { var series: String; var episode: Int }

/// El episodio siguiente de una serie, que se pide solo cuando hace falta (en las extensiones hay que resolver su vídeo).
/// Cada petición que devuelve `load` trae a su vez su propio `next`, así que se puede seguir episodio tras episodio.
final class NextUp: Hashable {
    let label: String
    let load: @MainActor () async throws -> PlaybackRequest?

    init(label: String, load: @escaping @MainActor () async throws -> PlaybackRequest?) {
        self.label = label
        self.load = load
    }

    static func == (a: NextUp, b: NextUp) -> Bool { a === b }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

struct ProgressEntry: Codable, Hashable, Identifiable {
    var id: String { key }
    var key: String
    var item: MediaItem
    var url: URL
    var title: String
    var subtitle: String?
    var position: Double
    var duration: Double
    var updatedAt: Date
    var headers: [String: String]? = nil
    var anime: AnimeRef? = nil

    var fraction: Double { duration > 0 ? min(1, position / duration) : 0 }

    var request: PlaybackRequest {
        PlaybackRequest(key: key, url: url, title: title, subtitle: subtitle, item: item, startAt: position, headers: headers ?? [:], anime: anime)
    }
}
