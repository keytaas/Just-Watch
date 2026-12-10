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
    /// Posición y duración, al medio segundo (para «Saltar opening» y «Siguiente episodio»).
    var time: Double = 0
    var duration: Double = 0
    /// El vídeo llegó al final.
    var ended = false

    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    @ObservationIgnored private var tracksApplied = false
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var lastReport = Date.distantPast
    @ObservationIgnored var onProgress: (@MainActor (Double, Double) -> Void)?

    /// Contenedores que AVPlayer no sabe abrir.
    static let unsupported: Set<String> = ["mkv", "avi", "wmv", "flv", "webm", "ts"]

    func start(_ request: PlaybackRequest, force: Bool = false) {
        failed = false
        failureReason = nil
        ended = false
        time = 0
        duration = 0
        isBuffering = true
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
                } else if status == .readyToPlay {
                    if request.startAt > 5 { self.player.seek(to: CMTime(seconds: request.startAt, preferredTimescale: 600)) }
                    if !request.isLive {
                        Task { @MainActor in
                            await TrackPrefs.apply(to: item)
                            self.tracksApplied = true
                        }
                    }
                }
            }
            .store(in: &cancellables)
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] s in self?.isBuffering = (s == .waitingToPlayAtSpecifiedRate) }
            .store(in: &cancellables)
        tracksApplied = false
        NotificationCenter.default.publisher(for: AVPlayerItem.mediaSelectionDidChangeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.tracksApplied else { return }   // lo que cambia el usuario, no lo que pone la app
                Task { @MainActor in await TrackPrefs.remember(from: item) }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.reportProgress()
                self?.ended = true
            }
            .store(in: &cancellables)

        player.replaceCurrentItem(with: item)
        player.play()

        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
    }

    private func tick(_ seconds: Double) {
        if seconds.isFinite { time = seconds }
        if let d = player.currentItem?.duration.seconds, d.isFinite { duration = d }
        if Date().timeIntervalSince(lastReport) >= 5 {
            lastReport = Date()
            reportProgress()
        }
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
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
    /// Lo que suena ahora: cambia al pasar al episodio siguiente.
    @State private var current: PlaybackRequest?
    @State private var skips: [AniSkip.Interval] = []
    /// Segundos que faltan para empezar el siguiente episodio (al acabar este).
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var loadingNext = false
    @State private var nextError: String?

    private var playing: PlaybackRequest { current ?? request }

    /// La petición con las cabeceras que pida su fuente (WebDAV, etc.).
    private func effective(_ r: PlaybackRequest) -> PlaybackRequest {
        guard r.headers.isEmpty else { return r }
        var x = r
        x.headers = model.playbackHeaders(for: r.item)
        return x
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if controller.failed {
                ExternalPlayerPanel(request: playing, reason: controller.failureReason) {
                    controller.start(effective(playing), force: true)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            } else {
                VideoPlayerView(player: controller.player).ignoresSafeArea()
                if controller.isBuffering || loadingNext {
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
        .overlay(alignment: .bottomTrailing) {
            if !controller.failed {
                actions
                    .padding(.trailing, 24)
                    .padding(.bottom, 96)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.smooth, value: controller.failed)
        .animation(.snappySpring, value: actionID)
        .statusBarHidden()
        .onAppear {
            NotificationCenter.default.post(name: .videoPlaybackWillStart, object: nil)
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            begin(request)
        }
        .onChange(of: controller.ended) { _, ended in
            if ended { endReached() }
        }
        .onDisappear {
            countdownTask?.cancel()
            controller.stop()
            SyncCenter.shared.soon()   // lo visto llega al PC en unos segundos
        }
        .alert("Siguiente episodio", isPresented: Binding(get: { nextError != nil }, set: { if !$0 { nextError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(nextError ?? "") }
    }

    // MARK: Botones de opening / siguiente

    private var opening: AniSkip.Interval? {
        skips.first { $0.kind == .opening && $0.contains(controller.time) }
    }

    private var ending: AniSkip.Interval? {
        skips.first { $0.kind == .ending && $0.contains(controller.time) }
    }

    /// Últimos 30 s cuando AniSkip no sabe dónde empieza el ending.
    private var nearEnd: Bool {
        controller.duration > 120 && controller.time > controller.duration - 30 && !skips.contains { $0.kind == .ending }
    }

    /// Qué botón toca (para animar el cambio).
    private var actionID: String {
        if countdown != nil { return "cuenta" }
        if opening != nil { return "op" }
        if playing.next != nil, ending != nil || nearEnd { return "sig" }
        if ending != nil { return "ed" }
        return ""
    }

    @ViewBuilder private var actions: some View {
        if let countdown, let next = playing.next {
            VStack(alignment: .trailing, spacing: 10) {
                Text("Siguiente: \(next.label) en \(countdown) s").font(.subheadline.weight(.semibold))
                HStack(spacing: 10) {
                    Button("Cancelar") { cancelCountdown() }
                        .buttonStyle(.bordered).tint(.white)
                    Button { goNext() } label: { Label("Ver ahora", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent).tint(Theme.accent)
                }
            }
            .padding(14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else if let op = opening {
            pill("Saltar opening", "forward.fill") { controller.seek(to: op.end) }
        } else if let next = playing.next, ending != nil || nearEnd {
            pill("Siguiente: \(next.label)", "forward.end.fill") { goNext() }
        } else if let ed = ending {
            pill("Saltar ending", "forward.fill") { controller.seek(to: ed.end) }
        }
    }

    private func pill(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.bold))
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.35)))
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
    }

    // MARK: Episodio actual y siguiente

    private func begin(_ r: PlaybackRequest) {
        skips = []
        controller.onProgress = { [weak model] pos, dur in model?.saveProgress(r, position: pos, duration: dur) }
        controller.start(effective(r))
        if let a = r.anime {
            Task {
                let found = await AniSkip.intervals(series: a.series, episode: a.episode)
                if playing.key == r.key { skips = found }
            }
        }
    }

    private func endReached() {
        guard playing.next != nil, countdown == nil, !loadingNext else { return }
        countdown = 5
        countdownTask = Task {
            while let c = countdown, c > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                countdown = c - 1
            }
            if !Task.isCancelled { goNext() }
        }
    }

    private func cancelCountdown() {
        countdownTask?.cancel()
        countdown = nil
    }

    private func goNext() {
        guard let up = playing.next, !loadingNext else { return }
        cancelCountdown()
        loadingNext = true
        controller.reportProgress()
        Task {
            defer { loadingNext = false }
            do {
                guard let n = try await up.load() else {
                    nextError = "No se encontró el siguiente episodio."
                    return
                }
                current = n
                begin(n)
            } catch {
                nextError = error.localizedDescription
            }
        }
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
