import SwiftUI

/// Bloque «Jellyfin» en Música › Listas: sus listas (p. ej. la que llena MeTube) se oyen aquí.
struct JellyfinMusicSection: View {
    @Environment(AppModel.self) private var model
    @State private var lists: [(source: JellyfinSource, id: String, name: String)] = []
    @State private var loaded = false

    var body: some View {
        if !model.sources.filter({ $0.kind == .jellyfin }).isEmpty {
            Section("Jellyfin") {
                if !loaded { ProgressView() }
                else if lists.isEmpty { Text("Su servidor no tiene listas.").foregroundStyle(.secondary) }
                ForEach(lists, id: \.id) { l in
                    NavigationLink { JellyfinPlaylistScreen(source: l.source, id: l.id, name: l.name) } label: {
                        Label(l.name, systemImage: "server.rack")
                    }
                }
            }
            .task {
                lists = await model.jellyfinPlaylists()
                loaded = true
            }
        }
    }
}

struct JellyfinPlaylistScreen: View {
    let source: JellyfinSource
    let id: String
    let name: String
    @Environment(MusicPlayer.self) private var player
    @State private var items: [MediaItem] = []
    @State private var error: String?
    @State private var loading = true

    private var queue: [QueueItem] {
        items.compactMap { it in
            guard let url = it.streamURL else { return nil }
            let parts = it.title.components(separatedBy: " — ")
            return QueueItem(trackID: nil, title: parts.count > 1 ? parts.dropFirst().joined(separator: " — ") : it.title,
                             artist: parts.count > 1 ? parts[0] : name, album: name,
                             source: .file(url), artwork: nil, artworkURL: it.posterURL)
        }
    }

    var body: some View {
        List {
            if !items.isEmpty {
                HStack {
                    Button { player.play(queue) } label: { Label("Reproducir", systemImage: "play.fill").frame(maxWidth: .infinity) }
                        .buttonStyle(.borderedProminent)
                    Button { player.play(queue, shuffled: true) } label: { Label("Aleatorio", systemImage: "shuffle").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                }
                .listRowSeparator(.hidden)
            }
            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                HStack(spacing: 12) {
                    ArtworkView(data: nil, url: it.posterURL).frame(width: 48, height: 48)
                    Text(it.title).lineLimit(2)
                    Spacer()
                }
                .contentShape(Rectangle())
                .onTapGesture { player.play(queue, startAt: i) }
            }
        }
        .listStyle(.plain)
        .overlay {
            if loading { ProgressView() }
            else if let error { ContentUnavailableView("No se pudo cargar", systemImage: "wifi.exclamationmark", description: Text(error)) }
            else if items.isEmpty { ContentUnavailableView("Lista vacía", systemImage: "music.note.list") }
        }
        .navigationTitle(name)
        .refreshable { await load() }
        .task { if items.isEmpty { await load() } }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            items = try await source.playlistItems(id).filter { $0.streamURL != nil }
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}
