import SwiftUI
import AVKit

struct NowPlayingView: View {
    @Environment(MusicPlayer.self) private var player
    @Environment(\.dismiss) private var dismiss
    @State private var scrubbing: Double?
    @State private var showQueue = false

    var body: some View {
        VStack(spacing: 24) {
            Capsule().fill(Color.secondary.opacity(0.5)).frame(width: 40, height: 5).padding(.top, 8)

            if let item = player.current {
                ArtworkView(item: item, cornerRadius: 16)
                    .shadow(radius: 20, y: 10)
                    .padding(.horizontal, 32)
                    .scaleEffect(player.isPlaying ? 1 : 0.88)
                    .animation(.spring(duration: 0.4), value: player.isPlaying)

                VStack(spacing: 4) {
                    Text(item.title.romaji).font(.title2.bold()).lineLimit(1)
                        .contextMenu { CopyNameButtons(title: item.title, artist: item.artist) }
                    Text(item.artist.romaji).font(.title3).foregroundStyle(.secondary).lineLimit(1)
                    if item.title.romaji != item.title {
                        Text(item.title).font(.footnote).foregroundStyle(.secondary.opacity(0.8)).lineLimit(1)
                    }
                    QualityBadge()
                }
                .padding(.horizontal)

                VStack(spacing: 4) {
                    Slider(value: Binding(
                        get: { scrubbing ?? player.currentTime },
                        set: { scrubbing = $0 }
                    ), in: 0...max(player.duration, 1), onEditingChanged: { editing in
                        if !editing, let s = scrubbing {
                            player.seek(to: s)
                            scrubbing = nil
                        }
                    })
                    HStack {
                        Text((scrubbing ?? player.currentTime).timeString)
                        Spacer()
                        Text("-" + max(player.duration - (scrubbing ?? player.currentTime), 0).timeString)
                    }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)

                HStack(spacing: 44) {
                    Button { player.previous() } label: { Image(systemName: "backward.fill") }
                    Button { player.togglePlayPause() } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill").font(.system(size: 72))
                    }
                    Button { player.next() } label: { Image(systemName: "forward.fill") }
                }
                .font(.system(size: 32))
                .buttonStyle(.plain)

                HStack {
                    Button { player.toggleShuffle() } label: {
                        Image(systemName: "shuffle").foregroundStyle(player.shuffle ? Color.accentColor : .secondary)
                    }
                    Spacer()
                    Button { player.cycleRepeat() } label: {
                        Image(systemName: player.repeatMode.symbol)
                            .foregroundStyle(player.repeatMode == .off ? .secondary : Color.accentColor)
                    }
                    Spacer()
                    sleepMenu
                    Spacer()
                    if let vid = player.current?.videoID {
                        YTMLikeButton(videoID: vid)
                        Spacer()
                        YTMDownloadButton(videoID: vid)
                        Spacer()
                    }
                    AirPlayButton().frame(width: 28, height: 28)
                    Spacer()
                    Button { showQueue = true } label: { Image(systemName: "list.bullet").foregroundStyle(.secondary) }
                }
                .font(.title3)
                .padding(.horizontal, 32)
            } else {
                ContentUnavailableView("Nada sonando", systemImage: "music.note")
            }
            Spacer(minLength: 0)
        }
        .background {
            if let item = player.current {
                ArtworkView(item: item, cornerRadius: 0)
                    .blur(radius: 60).opacity(0.5).ignoresSafeArea().scaleEffect(1.5)
            }
        }
        .sheet(isPresented: $showQueue) { QueueView() }
        .presentationDragIndicator(.hidden)
    }

    private var sleepMenu: some View {
        Menu {
            ForEach([5, 15, 30, 45, 60], id: \.self) { m in
                Button("\(m) minutos") { player.setSleepTimer(minutes: m) }
            }
            if player.sleepTimerEnd != nil {
                Button("Cancelar temporizador", role: .destructive) { player.setSleepTimer(minutes: nil) }
            }
        } label: {
            Image(systemName: player.sleepTimerEnd == nil ? "moon.zzz" : "moon.zzz.fill")
                .foregroundStyle(player.sleepTimerEnd == nil ? .secondary : Color.accentColor)
        }
    }
}

/// Apple Music–style badge showing what is actually playing.
struct QualityBadge: View {
    @Environment(MusicPlayer.self) private var player
    @AppStorage("spatialAudio") private var spatial = true

    var body: some View {
        HStack(spacing: 6) {
            if player.isLoading {
                ProgressView().controlSize(.mini)
                Text("Cargando…")
            } else if let label = player.qualityLabel {
                Image(systemName: label.contains("Lossless") ? "waveform.badge.magnifyingglass" : "waveform")
                Text(label)
                if spatial {
                    Text("·")
                    Image(systemName: "airpodspro")
                    Text("Espacial")
                }
            }
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8).padding(.vertical, 3)
        .background(.quaternary, in: Capsule())
        .padding(.top, 4)
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        return view
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
