import Foundation

/// Guardado simple en UserDefaults como JSON.
enum Store {
    static func load<T: Decodable>(_ type: T.Type, key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func save<T: Encodable>(_ value: T, key: String) {
        if let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    enum Keys {
        static let sources = "sources.v1"
        static let overrides = "sectionOverrides.v1"
        static let favorites = "favorites.v1"
        static let progress = "progress.v1"
        static let showAdult = "settings.showAdult"
        static let lockAdult = "settings.lockAdult"
        static let adultOnHome = "settings.adultOnHome"
    }
}
