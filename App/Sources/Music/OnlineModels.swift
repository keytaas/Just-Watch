import Foundation

/// A song found on YouTube Music.
struct OnlineSong: Identifiable, Hashable {
    let videoID: String
    let title: String
    let artist: String
    let album: String?
    let duration: Double?
    let thumbnailURL: URL?

    var id: String { videoID }

    var queueItem: QueueItem {
        QueueItem(trackID: nil, title: title, artist: artist, album: album ?? "",
                  source: .youtube(videoID), artwork: nil, artworkURL: thumbnailURL)
    }
}

/// An album, playlist or mix that can be played as a queue.
struct OnlineCollection: Identifiable, Hashable {
    let title: String
    let subtitle: String
    let thumbnailURL: URL?
    let playlistID: String

    var id: String { playlistID }
}

/// Un artista (se abre su radio).
struct OnlineArtist: Identifiable, Hashable {
    let id: String
    let name: String
    let subtitle: String
    let thumbnailURL: URL?
}

enum HomeItem: Identifiable, Hashable {
    case song(OnlineSong)
    /// Vídeo musical (miniatura 16:9).
    case video(OnlineSong)
    case collection(OnlineCollection)
    case album(OnlineCollection)
    case artist(OnlineArtist)

    var id: String {
        switch self {
        case .song(let s): return "s:" + s.videoID
        case .video(let s): return "v:" + s.videoID
        case .collection(let c): return "c:" + c.playlistID
        case .album(let c): return "a:" + c.playlistID
        case .artist(let a): return "r:" + a.id
        }
    }
}

struct HomeShelf: Identifiable, Hashable {
    let title: String
    let items: [HomeItem]
    var id: String { title }

    enum Style { case songs, videos, artists, covers }
    /// Cómo se dibuja: lista de canciones, vídeos anchos, artistas en círculo o portadas cuadradas.
    var style: Style {
        var songs = 0, videos = 0, artists = 0
        for i in items {
            switch i {
            case .song: songs += 1
            case .video: videos += 1
            case .artist: artists += 1
            default: break
            }
        }
        let n = max(items.count, 1)
        if artists * 2 > n { return .artists }
        if videos * 2 > n { return .videos }
        if songs * 2 > n { return .songs }
        return .covers
    }
}

/// Filtro de arriba del inicio («Relajarse», «Fiesta»…).
struct HomeChip: Identifiable, Hashable {
    let title: String
    let params: String
    var id: String { params }
}

/// Un género o estado de ánimo.
struct MoodTile: Identifiable, Hashable {
    let title: String
    let params: String
    /// Color ARGB.
    let color: UInt32
    var id: String { params }
}
