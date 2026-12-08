import Foundation

struct MangaSummary: Identifiable, Hashable, Codable {
    var id: String
    var provider: String
    var title: String
    var coverURL: URL?
    var description: String?
    var status: String?
    var year: Int?
    var contentRating: String?
    var tags: [String] = []
    var author: String?

    var isAdult: Bool { contentRating == "erotica" || contentRating == "pornographic" }

    var statusLabel: String? {
        switch status {
        case "ongoing": "En emisión"
        case "completed": "Completado"
        case "hiatus": "En pausa"
        case "cancelled": "Cancelado"
        default: nil
        }
    }
}

struct MangaChapter: Identifiable, Hashable, Codable {
    var id: String
    var number: String?
    var volume: String?
    var title: String?
    var language: String
    var group: String?
    var publishedAt: Date?
    var pageCount: Int

    var label: String {
        if let number { return "Cap. \(number)" }
        return title ?? "Oneshot"
    }

    var sortKey: Double { number.flatMap(Double.init) ?? -1 }

    var flag: String {
        switch language {
        case "es-la": "🇲🇽"
        case "es": "🇪🇸"
        case "en": "🇬🇧"
        default: language.uppercased()
        }
    }
}

struct MangaProgress: Codable, Hashable, Identifiable {
    var id: String { manga.id }
    var manga: MangaSummary
    var chapterID: String
    var chapterLabel: String
    var page: Int
    var pageCount: Int
    var updatedAt: Date
}

enum MangaList: String, CaseIterable, Identifiable, Hashable, Codable {
    case popular, latest, topRated, newest, adult

    var id: String { rawValue }

    var title: String {
        switch self {
        case .popular: "Populares"
        case .latest: "Recién actualizados"
        case .topRated: "Mejor valorados"
        case .newest: "Nuevos en MangaDex"
        case .adult: "Manga +18"
        }
    }

    var icon: String {
        switch self {
        case .popular: "flame.fill"
        case .latest: "clock.fill"
        case .topRated: "star.fill"
        case .newest: "sparkles"
        case .adult: "heart.fill"
        }
    }
}

enum MangaLanguage: String, CaseIterable, Identifiable, Codable {
    case spanishFirst, spanish, english

    var id: String { rawValue }

    var title: String {
        switch self {
        case .spanishFirst: "Español, y si no hay, inglés"
        case .spanish: "Solo español"
        case .english: "Solo inglés"
        }
    }

    /// Por orden de preferencia.
    var codes: [String] {
        switch self {
        case .spanishFirst: ["es-la", "es", "en"]
        case .spanish: ["es-la", "es"]
        case .english: ["en"]
        }
    }
}

/// Contrato para cualquier fuente de manga (MangaDex ahora; WebDAV con CBZ, etc. más adelante).
protocol MangaProvider: AnyObject {
    var id: String { get }
    var name: String { get }
    func list(_ list: MangaList, offset: Int, languages: [String], includeAdult: Bool) async throws -> [MangaSummary]
    func search(_ query: String, languages: [String], includeAdult: Bool) async throws -> [MangaSummary]
    func detail(_ manga: MangaSummary) async throws -> MangaSummary
    func chapters(for manga: MangaSummary, languages: [String]) async throws -> [MangaChapter]
    func pages(for chapter: MangaChapter, dataSaver: Bool) async throws -> [URL]
}
