import SwiftUI
import SwiftData

enum SongSort: String, CaseIterable, Identifiable {
    case title = "Título", artist = "Artista", added = "Recientes", plays = "Más escuchadas"
    var id: String { rawValue }
}

struct MusicLibraryView: View {
    @Environment(MusicPlayer.self) private var player
    @Environment(\.modelContext) private var context
    @Query private var tracks: [Track]
    @State private var search = ""
    @State private var sort: SongSort = .title
    @State private var showImporter = false
    @State private var favoritesOnly = false
    @State private var importMessage: String?

    private var visible: [Track] {
        var list = tracks
        if favoritesOnly { list = list.filter(\.isFavorite) }
        if !search.isEmpty {
            list = list.filter {
                $0.title.localizedCaseInsensitiveContains(search) ||
                $0.artist.localizedCaseInsensitiveContains(search) ||
                $0.album.localizedCaseInsensitiveContains(search)
            }
        }
        switch sort {
        case .title: return list.sorted { $0.title.localizedCompare($1.title) == .orderedAscending }
        case .artist: return list.sorted { ($0.artist, $0.title) < ($1.artist, $1.title) }
        case .added: return list.sorted { $0.addedAt > $1.addedAt }
        case .plays: return list.sorted { $0.playCount > $1.playCount }
        }
    }

    var body: some View {
        let items = visible
        List {
            if tracks.isEmpty {
                ContentUnavailableView {
                    Label("Aún no hay música", systemImage: "music.note")
                } description: {
                    Text("Busque canciones en «Buscar» y pulse «Guardar en biblioteca». También puede importar archivos propios con el botón +.")
                }
                .listRowSeparator(.hidden)
            } else {
                HStack {
                    Button { player.play(items.map(\.queueItem)) } label: {
                        Label("Reproducir", systemImage: "play.fill").frame(maxWidth: .infinity)
                    }
                    Button { player.play(items.map(\.queueItem), shuffled: true) } label: {
                        Label("Aleatorio", systemImage: "shuffle").frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.bordered)
                .listRowSeparator(.hidden)

                ForEach(Array(items.enumerated()), id: \.element.id) { index, track in
                    TrackRow(track: track)
                        .onTapGesture { player.play(items.map(\.queueItem), startAt: index) }
                        .contextMenu { TrackMenu(track: track) }
                        .swipeActions {
                            Button(role: .destructive) { delete(track) } label: { Label("Borrar", systemImage: "trash") }
                            Button { player.addToQueue(track.queueItem) } label: { Label("Cola", systemImage: "text.append") }.tint(.orange)
                        }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle("Biblioteca")
        .searchable(text: $search, prompt: "Buscar en su música")
        .refreshable { await rescan() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker("Ordenar", selection: $sort) {
                        ForEach(SongSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Toggle("Solo favoritos", isOn: $favoritesOnly)
                } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showImporter = true } label: { Image(systemName: "plus") }
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: LibraryImporter.audioTypes, allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task {
                let n = await LibraryImporter.importFiles(urls, into: context)
                importMessage = "\(n) canciones importadas"
            }
        }
        .alert(importMessage ?? "", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
    }

    private func rescan() async {
        let n = await LibraryImporter.scanDocuments(into: context)
        if n > 0 { importMessage = "\(n) canciones nuevas encontradas" }
    }

    private func delete(_ track: Track) {
        if !track.isOnline { try? FileManager.default.removeItem(at: track.fileURL) }
        context.delete(track)
    }
}
