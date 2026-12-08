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

enum HomeItem: Identifiable, Hashable {
    case song(OnlineSong)
    case collection(OnlineCollection)

    var id: String {
        switch self {
        case .song(let s): return "s:" + s.videoID
        case .collection(let c): return "c:" + c.playlistID
        }
    }
}

struct HomeShelf: Identifiable, Hashable {
    let title: String
    let items: [HomeItem]
    var id: String { title }
}
