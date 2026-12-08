import SwiftUI
import SwiftData

struct AlbumGroup: Identifiable, Hashable {
    let name: String
    let artist: String
    var id: String { "\(artist)\u{1F}\(name)" }
}

struct AlbumsView: View {
    @Query private var tracks: [Track]

    private var albums: [(AlbumGroup, [Track])] {
        Dictionary(grouping: tracks) { AlbumGroup(name: $0.album, artist: $0.artist) }
            .map { ($0.key, $0.value.sorted { $0.title < $1.title }) }
            .sorted { $0.0.name.localizedCompare($1.0.name) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 20) {
                ForEach(albums, id: \.0.id) { album, songs in
                    NavigationLink {
                        TrackListView(title: album.name, tracks: songs)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ArtworkView(data: songs.first(where: { $0.artwork != nil })?.artwork, cornerRadius: 10)
                            Text(album.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
        .navigationTitle("Álbumes")
        .overlay {
            if tracks.isEmpty { ContentUnavailableView("Sin álbumes", systemImage: "square.stack") }
        }
    }
}

/// Generic list of tracks with play/shuffle header.
struct TrackListView: View {
    @Environment(MusicPlayer.self) private var player
    let title: String
    let tracks: [Track]
    var onDelete: ((IndexSet) -> Void)?
    var onMove: ((IndexSet, Int) -> Void)?

    var body: some View {
        List {
            HStack {
                Button { player.play(tracks.map(\.queueItem)) } label: {
                    Label("Reproducir", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                Button { player.play(tracks.map(\.queueItem), shuffled: true) } label: {
                    Label("Aleatorio", systemImage: "shuffle").frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(.bordered)
            .disabled(tracks.isEmpty)
            .listRowSeparator(.hidden)

            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                TrackRow(track: track)
                    .onTapGesture { player.play(tracks.map(\.queueItem), startAt: index) }
                    .contextMenu { TrackMenu(track: track) }
            }
            .onDelete(perform: onDelete)
            .onMove(perform: onMove)
        }
        .listStyle(.plain)
        .navigationTitle(title)
        .toolbar {
            if onMove != nil { EditButton() }
        }
    }
}
