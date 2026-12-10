import SwiftUI
import SwiftData

struct TrackRow: View {
    @Environment(MusicPlayer.self) private var player
    let track: Track

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(data: track.artwork, url: track.artworkURL).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title.romaji).lineLimit(1)
                    .foregroundStyle(player.current?.trackID == track.id ? Color.accentColor : .primary)
                Text(track.artist.romaji).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if track.isOnline {
                Image(systemName: "icloud").font(.caption).foregroundStyle(.secondary)
            }
            if track.isFavorite {
                Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink)
            }
        }
        .contentShape(Rectangle())
    }
}

/// Shared context menu for a track.
struct TrackMenu: View {
    @Environment(MusicPlayer.self) private var player
    @Query(sort: \Playlist.name) private var playlists: [Playlist]
    let track: Track

    var body: some View {
        Button { player.playNext(track.queueItem) } label: { Label("Reproducir a continuación", systemImage: "text.insert") }
        Button { player.addToQueue(track.queueItem) } label: { Label("Añadir a la cola", systemImage: "text.append") }
        Button { track.isFavorite.toggle() } label: {
            Label(track.isFavorite ? "Quitar de favoritos" : "Favorito", systemImage: track.isFavorite ? "heart.slash" : "heart")
        }
        if !playlists.isEmpty {
            Menu {
                ForEach(playlists) { list in
                    Button(list.name) { list.trackIDs.append(track.id) }
                }
            } label: { Label("Añadir a lista", systemImage: "music.note.list") }
        }
    }
}
