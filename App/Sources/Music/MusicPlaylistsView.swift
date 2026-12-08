import SwiftUI
import SwiftData

struct MusicPlaylistsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Playlist.createdAt, order: .reverse) private var playlists: [Playlist]
    @Query(filter: #Predicate<Track> { $0.isFavorite == true }) private var favorites: [Track]
    @Query(sort: \Track.playCount, order: .reverse) private var byPlays: [Track]
    @State private var newName = ""
    @State private var showNew = false
    @State private var showLogin = false

    var body: some View {
        List {
            Section("Automáticas") {
                NavigationLink { TrackListView(title: "Favoritos", tracks: favorites) } label: {
                    Label("Favoritos", systemImage: "heart.fill")
                }
                NavigationLink {
                    TrackListView(title: "Más escuchadas", tracks: Array(byPlays.filter { $0.playCount > 0 }.prefix(50)))
                } label: {
                    Label("Más escuchadas", systemImage: "chart.bar.fill")
                }
            }
            YTMLibrarySection(showLogin: $showLogin)
            JellyfinMusicSection()
            Section("Mis listas") {
                ForEach(playlists) { list in
                    NavigationLink { PlaylistDetailView(playlist: list) } label: {
                        VStack(alignment: .leading) {
                            Text(list.name)
                            Text("\(list.trackIDs.count) canciones").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in for i in offsets { context.delete(playlists[i]) } }
            }
        }
        .navigationTitle("Listas")
        .fullScreenCover(isPresented: $showLogin) { YTMLoginView() }
        .toolbar {
            Button { showNew = true } label: { Image(systemName: "plus") }
        }
        .alert("Nueva lista", isPresented: $showNew) {
            TextField("Nombre", text: $newName)
            Button("Crear") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { context.insert(Playlist(name: name)) }
                newName = ""
            }
            Button("Cancelar", role: .cancel) { newName = "" }
        }
    }
}

struct PlaylistDetailView: View {
    @Bindable var playlist: Playlist
    @Query private var allTracks: [Track]

    private var tracks: [Track] {
        let byID = Dictionary(uniqueKeysWithValues: allTracks.map { ($0.id, $0) })
        return playlist.trackIDs.compactMap { byID[$0] }
    }

    var body: some View {
        TrackListView(
            title: playlist.name,
            tracks: tracks,
            onDelete: { offsets in
                let ids = tracks.map(\.id)
                let remove = Set(offsets.map { ids[$0] })
                playlist.trackIDs.removeAll { remove.contains($0) }
            },
            onMove: { source, dest in
                var ids = tracks.map(\.id)
                ids.move(fromOffsets: source, toOffset: dest)
                playlist.trackIDs = ids
            }
        )
        .overlay {
            if tracks.isEmpty {
                ContentUnavailableView("Lista vacía", systemImage: "music.note.list",
                                       description: Text("Mantenga pulsada una canción y elija «Añadir a lista»."))
            }
        }
    }
}
