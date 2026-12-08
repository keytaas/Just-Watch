import SwiftUI
import SwiftData

enum MusicPage: String, CaseIterable, Identifiable {
    case home = "Inicio", search = "Buscar", library = "Biblioteca", playlists = "Listas"
    var id: String { rawValue }
}

/// The "Música" tab: everything from JustListen lives here.
struct MusicRootView: View {
    var body: some View {
        NavigationStack { MusicContent() }
    }
}

/// Contenido de Música sin su propia navegación (para meterlo en Explorar).
struct MusicContent: View {
    @SceneStorage("musicPage") private var page: MusicPage = .home

    var body: some View {
        Group {
            Group {
                switch page {
                case .home: MusicHomeView()
                case .search: MusicSearchView()
                case .library: MusicLibraryView()
                case .playlists: MusicPlaylistsView()
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                Picker("Sección", selection: $page) {
                    ForEach(MusicPage.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 6)
                .background(.bar)
            }
        }
        .navigationTitle("Música")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Mini player, now-playing sheet and error alerts, shared by every tab of the app.
struct MusicHost: ViewModifier {
    @Environment(MusicPlayer.self) private var player
    @Environment(\.modelContext) private var context
    @State private var showNowPlaying = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if player.current != nil {
                    MiniPlayerView { showNowPlaying = true }
                        .padding(.bottom, 49)
                }
            }
            .sheet(isPresented: $showNowPlaying) { NowPlayingView() }
            .alert("Ups", isPresented: Binding(get: { player.errorMessage != nil }, set: { if !$0 { player.errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(player.errorMessage ?? "")
            }
            .alert("Descargar", isPresented: Binding(get: { YTMAccount.shared.notice != nil && !showNowPlaying }, set: { if !$0 { YTMAccount.shared.notice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(YTMAccount.shared.notice ?? "") }
            .onReceive(NotificationCenter.default.publisher(for: .videoPlaybackWillStart)) { _ in
                player.pause()
            }
            .task {
                player.onTrackStarted = { id in
                    let descriptor = FetchDescriptor<Track>(predicate: #Predicate { $0.id == id })
                    if let track = try? context.fetch(descriptor).first {
                        track.playCount += 1
                        track.lastPlayedAt = .now
                    }
                }
                _ = await LibraryImporter.scanDocuments(into: context)
            }
    }
}

extension Notification.Name {
    /// Posted by the video player so music stops before a video starts.
    static let videoPlaybackWillStart = Notification.Name("videoPlaybackWillStart")
}
