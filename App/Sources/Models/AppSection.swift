import SwiftUI

/// Los apartados de la app. Las categorías de cada fuente se reparten aquí.
enum AppSection: String, CaseIterable, Identifiable, Codable, Hashable {
    case anime, hentai, jav, manga, movies, series, live, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .anime: "Anime"
        case .hentai: "Hentai"
        case .jav: "JAV"
        case .manga: "Manga"
        case .movies: "Películas"
        case .series: "Series"
        case .live: "TV en vivo"
        case .other: "Otros"
        }
    }

    var subtitle: String {
        switch self {
        case .anime: "Series y películas de anime"
        case .hentai: "Contenido +18"
        case .jav: "Películas JAV en español"
        case .manga: "Manga, manhwa y cómics"
        case .movies: "Todo el cine"
        case .series: "Temporadas completas"
        case .live: "Canales en directo"
        case .other: "Lo que no encaja en otro lado"
        }
    }

    var icon: String {
        switch self {
        case .anime: "sparkles"
        case .hentai: "flame.fill"
        case .jav: "play.rectangle.on.rectangle.fill"
        case .manga: "book.fill"
        case .movies: "film.fill"
        case .series: "tv.fill"
        case .live: "dot.radiowaves.left.and.right"
        case .other: "square.grid.2x2.fill"
        }
    }

    var colors: [Color] {
        switch self {
        case .anime: [Color(red: 0.38, green: 0.55, blue: 1.0), Color(red: 0.62, green: 0.35, blue: 1.0)]
        case .hentai: [Color(red: 1.0, green: 0.30, blue: 0.50), Color(red: 0.85, green: 0.15, blue: 0.75)]
        case .jav: [Color(red: 0.95, green: 0.20, blue: 0.35), Color(red: 0.45, green: 0.15, blue: 0.70)]
        case .manga: [Color(red: 1.0, green: 0.62, blue: 0.25), Color(red: 1.0, green: 0.35, blue: 0.35)]
        case .movies: [Color(red: 0.95, green: 0.25, blue: 0.30), Color(red: 0.55, green: 0.10, blue: 0.35)]
        case .series: [Color(red: 0.20, green: 0.80, blue: 0.70), Color(red: 0.15, green: 0.45, blue: 0.85)]
        case .live: [Color(red: 0.30, green: 0.85, blue: 0.45), Color(red: 0.10, green: 0.55, blue: 0.50)]
        case .other: [Color(red: 0.55, green: 0.55, blue: 0.65), Color(red: 0.30, green: 0.30, blue: 0.42)]
        }
    }

    var gradient: LinearGradient {
        LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var isAdult: Bool { self == .hentai || self == .jav }
}

/// Decide en qué apartado cae cada categoría, por palabras clave en su nombre.
enum SectionClassifier {
    private static let adult = ["hentai", "xxx", "adult", "+18", "18+", "porn", "uncensored", "sin censura", "erotic", "erótic", "h-anime", "hanime"]
    private static let adultExceptions = ["adult swim"]
    private static let manga = ["manga", "manhwa", "manhua", "comic", "cómic", "webtoon", "doujin"]
    private static let anime = ["anime", "animé", "crunchyroll", "funimation", "donghua", "japon", "japan", "otaku", "shonen", "shōnen", "isekai", "ova", "ona"]

    static func section(for category: MediaCategory) -> AppSection {
        let name = " " + category.name.lowercased() + " "
        if ["jav", "av idol", "gravure"].contains(where: { containsWord($0, in: name) }) { return .jav }
        if category.name.range(of: "^h[\\s_-]*(fotos|videos|vídeos|anime|manga|doujin)\\b|^h$", options: [.regularExpression, .caseInsensitive]) != nil { return .hentai }
        if adult.contains(where: { containsWord($0, in: name) }) && !adultExceptions.contains(where: { name.contains($0) }) {
            return .hentai
        }
        if manga.contains(where: { name.contains($0) }) { return .manga }
        if anime.contains(where: { containsWord($0, in: name) }) { return .anime }
        switch category.kind {
        case .live: return .live
        case .movie: return .movies
        case .series, .episode: return .series
        }
    }

    /// Para palabras cortas ("ova") exige que no estén pegadas a otras letras.
    private static func containsWord(_ word: String, in text: String) -> Bool {
        guard word.count <= 4 else { return text.contains(word) }
        var searchRange = text.startIndex..<text.endIndex
        while let r = text.range(of: word, range: searchRange) {
            let before = r.lowerBound == text.startIndex ? nil : text[text.index(before: r.lowerBound)]
            let after = r.upperBound == text.endIndex ? nil : text[r.upperBound]
            let okBefore = before.map { !$0.isLetter } ?? true
            let okAfter = after.map { !$0.isLetter } ?? true
            if okBefore && okAfter { return true }
            searchRange = r.upperBound..<text.endIndex
        }
        return false
    }
}
