import Foundation

/// Lo que el widget «Continuar viendo» enseña: la app lo escribe en el contenedor compartido (App Group).
struct ContinueSnapshot: Codable {
    struct Entry: Codable, Hashable, Identifiable {
        var id: String
        var title: String
        var subtitle: String?
        var progress: Double
        /// Nombre del archivo de la portada en la carpeta compartida (o nada).
        var poster: String?
    }
    var entries: [Entry]
    var updated: Date

    static let group = "group.com.keytaas.justwatch"
    static var folder: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) }
    static var file: URL? { folder?.appendingPathComponent("continue.json") }

    static func load() -> ContinueSnapshot? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(ContinueSnapshot.self, from: data)
    }
}
