import Foundation

/// Algo guardado en favoritos o en una lista: un título de sus servidores,
/// un manga o un elemento de las fuentes integradas (anime, H, JAV, manga).
struct SavedEntry: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case media, manga, ext }

    var kind: Kind
    var media: MediaItem?
    var manga: MangaSummary?
    var extID: Int?
    var extLink: String?
    var extName: String?
    var extImage: URL?
    var extCategory: String?

    var id: String {
        switch kind {
        case .media: "m:\(media?.id ?? "")"
        case .manga: "g:\(manga?.id ?? "")"
        case .ext: "e:\(extID ?? 0):\(extLink ?? "")"
        }
    }

    var title: String {
        switch kind {
        case .media: media?.title ?? ""
        case .manga: manga?.title ?? ""
        case .ext: extName ?? ""
        }
    }

    var imageURL: URL? {
        switch kind {
        case .media: media?.posterURL
        case .manga: manga?.coverURL
        case .ext: extImage
        }
    }

    static func media(_ m: MediaItem) -> SavedEntry { SavedEntry(kind: .media, media: m) }
    static func manga(_ m: MangaSummary) -> SavedEntry { SavedEntry(kind: .manga, manga: m) }
    static func ext(_ e: ExtensionInfo, _ it: ExtItem) -> SavedEntry {
        SavedEntry(kind: .ext, extID: e.id, extLink: it.link, extName: it.name, extImage: it.imageUrl, extCategory: e.category.rawValue)
    }

    var extItem: ExtItem? {
        guard kind == .ext, let extLink else { return nil }
        return ExtItem(name: extName ?? "", imageUrl: extImage, link: extLink)
    }
}

/// Lista de reproducción propia del usuario (vídeo, manga y fuentes integradas).
struct UserPlaylist: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var entries: [SavedEntry] = []
    var createdAt = Date()
}
