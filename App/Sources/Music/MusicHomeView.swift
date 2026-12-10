import SwiftUI

struct MusicHomeView: View {
    @Environment(MusicPlayer.self) private var player
    @State private var shelves: [HomeShelf] = []
    @State private var error: String?
    @State private var loading = false
    @State private var showSettings = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 28) {
                if let error {
                    ContentUnavailableView {
                        Label("No se pudo cargar el inicio", systemImage: "wifi.exclamationmark")
                    } description: { Text(error) } actions: {
                        Button("Reintentar") { Task { await load() } }
                    }
                }
                ForEach(shelves) { shelf in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(shelf.title).font(.title3.bold()).padding(.horizontal)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(shelf.items) { item in
                                    card(item)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }
            }
            .padding(.vertical)
        }
        .overlay { if loading && shelves.isEmpty { ProgressView() } }
        .toolbar {
            Button { showSettings = true } label: { Image(systemName: "gearshape") }
        }
        .sheet(isPresented: $showSettings) { MusicSettingsView() }
        .refreshable { await load() }
        .task { if shelves.isEmpty { await load() } }
    }

    @ViewBuilder
    private func card(_ item: HomeItem) -> some View {
        switch item {
        case .song(let song):
            Button { player.playRadio(from: song) } label: {
                cardBody(url: song.thumbnailURL, title: song.title, subtitle: song.artist)
            }
            .buttonStyle(.plain)
            .contextMenu { OnlineSongMenu(song: song) }
        case .collection(let c):
            Button { player.playCollection(c) } label: {
                cardBody(url: c.thumbnailURL, title: c.title, subtitle: c.subtitle)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button { player.playCollection(c) } label: { Label("Reproducir", systemImage: "play") }
                Button { player.playCollection(c, shuffled: true) } label: { Label("Aleatorio", systemImage: "shuffle") }
            }
        }
    }

    private func cardBody(url: URL?, title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ArtworkView(data: nil, url: url, cornerRadius: 10).frame(width: 150, height: 150)
            Text(title.romaji).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(subtitle.romaji).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: 150)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            shelves = try await InnerTube.shared.home()
            error = shelves.isEmpty ? "YouTube Music no devolvió contenido." : nil
        } catch {
            // Al cambiar de pestaña o refrescar, SwiftUI cancela la tarea: eso no es un fallo.
            if error.isCancellation { return }
            self.error = error.localizedDescription
        }
    }
}

extension Error {
    /// Cancelaciones (tarea de SwiftUI o URLSession cancelada): no se muestran como error.
    var isCancellation: Bool {
        if self is CancellationError { return true }
        if let u = self as? URLError, u.code == .cancelled { return true }
        let ns = self as NSError
        return ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled
    }
}
