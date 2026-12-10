import SwiftUI
import AVFoundation
import SwiftData

@main
struct JustWatchApp: App {
    @State private var model = AppModel()
    @State private var music = MusicPlayer()
    @State private var showSplash = true

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        Theme.configureAppearance()
        _ = YTMAccount.shared
        _ = DataSaver.shared   // empieza a vigilar la red (datos móviles / Datos reducidos)
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView()
                    .environment(model)
                    .environment(music)
                    .tint(Theme.accent)
                    .task { await PrivateRepo.shared.autoSync() }
                if showSplash {
                    IntroSplash { showSplash = false }
                        .transition(.opacity)
                        .zIndex(1)
                }
            }
            .preferredColorScheme(.dark)
        }
        .modelContainer(for: [Track.self, Playlist.self])
    }
}
