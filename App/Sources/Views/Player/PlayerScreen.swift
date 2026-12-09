import SwiftUI
import AVKit
import Combine

@MainActor
@Observable
final class PlayerController {
    let player = AVPlayer()
    var failed = false
    var failureReason: String?
    var isBuffering = true

    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored var onProgress: (@MainActor (Double, Double) -> Void)?

    /// Contenedores que AVPlayer no sabe abrir.
    static let unsupported: Set<String> = ["mkv", "avi", "wmv", "flv", "webm", "ts"]

    func start(_ request: PlaybackRequest, force: Bool = false) {
        failed = false
        failureReason = nil
        let ext = request.fileExtension
        if !force && !request.isLive && Self.unsupported.contains(ext) {
            failed = true
            failureReason = "El formato .\(ext) no es compatible con el reproductor de iOS."
            return
        }
        let asset = request.headers.isEmpty
            ? AVURLAsset(url: request.url)
            : AVURLAsset(url: request.url, options: ["AVURLAssetHTTPHeaderFieldsKey": request.headers])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = request.isLive ? 4 : 0
        if DataSaver.shared.isOn {   // ahorro de datos: ~480p (en HLS con varias calidades; Jellyfin ya manda la ligera)
            item.preferredPeakBitRate = DataSaver.videoPeakBitRate
            item.preferredMaximumResolution = DataSaver.videoMaxSize
        }
        item.externalMetadata = Self.metadata(request)

        cancellables.removeAll()
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                if status == .failed {
                    self.failed = true
                    self.failureReason = item.error?.localizedDescription ?? "No se pudo reproducir."
                    self.isBuffering = false
                } else if status == .readyToPlay, request.startAt > 5 {
                    self.player.seek(to: CMTime(seconds: request.startAt, preferredTimescale: 600))
                }
            }
            .store(in: &cancellables)
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] s in self?.isBuffering = (s == .waitingToPlayAtSpecifiedRate) }
            .store(in: &cancellables)

        player.replaceCurrentItem(with: item)
        player.play()

        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 1), queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reportProgress() }
        }
    }

    func reportProgress() {
        guard let item = player.currentItem else { return }
        let pos = player.currentTime().seconds
        let dur = item.duration.seconds
        if pos.isFinite, dur.isFinite { onProgress?(pos, dur) }
    }

    func stop() {
        reportProgress()
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.replaceCurrentItem(with: nil)
        cancellables.removeAll()
    }

    private static func metadata(_ r: PlaybackRequest) -> [AVMetadataItem] {
        func make(_ id: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = id
            m.value = value as NSString
            m.extendedLanguageTag = "und"
            return m.copy() as! AVMetadataItem
        }
        var items = [make(.commonIdentifierTitle, r.title)]
        if let s = r.subtitle { items.append(make(.iTunesMetadataTrackSubTitle, s)) }
        return items
    }
}

struct PlayerScreen: View {
    let request: PlaybackRequest
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var controller = PlayerController()

    /// La petición con las cabeceras que pida su fuente (WebDAV, etc.).
    private var effectiveRequest: PlaybackRequest {
        guard request.headers.isEmpty else { return request }
        var r = request
        r.headers = model.playbackHeaders(for: request.item)
        return r
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if controller.failed {
                ExternalPlayerPanel(request: request, reason: controller.failureReason) {
                    controller.start(effectiveRequest, force: true)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            } else {
                VideoPlayerView(player: controller.player).ignoresSafeArea()
                if controller.isBuffering {
                    ProgressView().tint(.white).scaleEffect(1.5).allowsHitTesting(false)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(12)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .padding()
            .opacity(controller.failed ? 1 : 0.85)
        }
        .animation(.smooth, value: controller.failed)
        .statusBarHidden()
        .onAppear {
            NotificationCenter.default.post(name: .videoPlaybackWillStart, object: nil)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            let req = request
            controller.onProgress = { [weak model] pos, dur in model?.saveProgress(req, position: pos, duration: dur) }
            controller.start(effectiveRequest)
        }
        .onDisappear { controller.stop() }
    }
}

struct VideoPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.entersFullScreenWhenPlaybackBegins = false
        vc.videoGravity = .resizeAspect
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
    }
}

/// Cuando iOS no puede abrir el archivo: ofrecer VLC, Infuse, Outplayer o copiar el enlace.
struct ExternalPlayerPanel: View {
    let request: PlaybackRequest
    let reason: String?
    var onRetry: () -> Void
    @Environment(\.openURL) private var openURL
    @State private var copied = false

    private var encoded: String {
        request.url.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? request.url.absoluteString
    }

    private var players: [(String, String, URL?)] {
        [
            ("VLC", "cone.fill", URL(string: "vlc-x-callback://x-callback-url/stream?url=\(encoded)")),
            ("Infuse", "play.square.stack.fill", URL(string: "infuse://x-callback-url/play?url=\(encoded)")),
            ("Outplayer", "play.rectangle.fill", URL(string: "outplayer://\(request.url.absoluteString)")),
        ]
    }

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "film.stack")
                .font(.system(size: 48))
                .foregroundStyle(Theme.gradient)
            Text(request.title).font(.title3.bold()).multilineTextAlignment(.center)
            if let reason {
                Text(reason).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Text("Ábrelo con otro reproductor:").font(.subheadline.weight(.semibold)).padding(.top, 6)
            HStack(spacing: 12) {
                ForEach(players, id: \.0) { p in
                    Button {
                        if let url = p.2 { openURL(url) }
                    } label: {
                        VStack(spacing: 6) {
                            Image(systemName: p.1).font(.title2)
                            Text(p.0).font(.caption.weight(.semibold))
                        }
                        .frame(width: 92, height: 76)
                        .background(Theme.surfaceStrong, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            HStack(spacing: 12) {
                Button {
                    UIPasteboard.general.url = request.url
                    withAnimation(.snappySpring) { copied = true }
                } label: {
                    Label(copied ? "Copiado" : "Copiar enlace", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                }
                Button("Intentar aquí", action: onRetry)
            }
            .buttonStyle(.bordered)
            .tint(.white)
        }
        .padding(30)
    }
}
