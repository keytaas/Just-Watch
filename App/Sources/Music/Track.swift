import Foundation
import SwiftData

@Model
final class Track {
    @Attribute(.unique) var id: UUID
    var title: String
    var artist: String
    var album: String
    var duration: Double
    /// File name inside the app's Music folder.
    var fileName: String
    @Attribute(.externalStorage) var artwork: Data?
    var addedAt: Date
    var playCount: Int
    var isFavorite: Bool
    var lastPlayedAt: Date?
    /// Set for songs saved from YouTube Music; local files leave it nil.
    var videoID: String?
    var artworkURLString: String?

    init(title: String, artist: String, album: String, duration: Double, fileName: String, artwork: Data?) {
        self.id = UUID()
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.fileName = fileName
        self.artwork = artwork
        self.addedAt = .now
        self.playCount = 0
        self.isFavorite = false
    }

    convenience init(online song: OnlineSong) {
        self.init(title: song.title, artist: song.artist, album: song.album ?? "", duration: song.duration ?? 0, fileName: "", artwork: nil)
        self.videoID = song.videoID
        self.artworkURLString = song.thumbnailURL?.absoluteString
    }

    var isOnline: Bool { videoID != nil }
    var fileURL: URL { MusicStorage.folder.appendingPathComponent(fileName) }
    var artworkURL: URL? { artworkURLString.flatMap(URL.init(string:)) }

    var queueItem: QueueItem {
        QueueItem(trackID: id, title: title, artist: artist, album: album,
                  source: videoID.map { .youtube($0) } ?? .file(fileURL),
                  artwork: artwork, artworkURL: artworkURL)
    }
}

@Model
final class Playlist {
    @Attribute(.unique) var id: UUID
    var name: String
    var createdAt: Date
    /// Ordered list of track ids.
    var trackIDs: [UUID]

    init(name: String) {
        self.id = UUID()
        self.name = name
        self.createdAt = .now
        self.trackIDs = []
    }
}

/// A value snapshot of a track, safe to keep in the playback queue.
struct QueueItem: Identifiable, Equatable {
    enum Source: Equatable {
        case file(URL)
        case youtube(String)
    }

    let id = UUID()
    let trackID: UUID?
    let title: String
    let artist: String
    let album: String
    let source: Source
    let artwork: Data?
    let artworkURL: URL?

    var videoID: String? {
        if case .youtube(let id) = source { return id }
        return nil
    }

    static func == (lhs: QueueItem, rhs: QueueItem) -> Bool { lhs.id == rhs.id }
}

enum MusicStorage {
    static var folder: URL {
        let url = URL.documentsDirectory.appendingPathComponent("Music", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }
}
