import SwiftUI
import AVFoundation
import SwiftData

@main
struct JustWatchApp: App {
    @State private var model = AppModel()
    @State private var music = MusicPlayer()

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        Theme.configureAppearance()
        _ = YTMAccount.shared
        _ = DataSaver.shared   // empieza a vigilar la red (datos móviles / Datos reducidos)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .environment(music)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .task { await PrivateRepo.shared.autoSync() }
        }
        .modelContainer(for: [Track.self, Playlist.self])
    }
}
