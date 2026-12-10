import Foundation
import AVFoundation
import MediaPlayer
import Observation
import UIKit
import SwiftUI

enum RepeatMode: CaseIterable {
    case off, all, one

    var symbol: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

@Observable
@MainActor
final class MusicPlayer {
    private(set) var queue: [QueueItem] = []
    private(set) var currentIndex: Int?
    private(set) var isPlaying = false
    var currentTime: Double = 0
    private(set) var duration: Double = 0
    private(set) var shuffle = false
    var repeatMode: RepeatMode = .off
    private(set) var sleepTimerEnd: Date?
    /// True while a YouTube stream is being resolved.
    private(set) var isLoading = false
    /// Codec and bitrate of the current stream, e.g. "AAC · 256 kbps".
    private(set) var qualityLabel: String?
    var errorMessage: String?

    /// Called with the track id each time a track starts, so the library can count plays.
    var onTrackStarted: ((UUID) -> Void)?

    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var interruptionObserver: NSObjectProtocol?
    @ObservationIgnored private var sleepTask: Task<Void, Never>?
    @ObservationIgnored private var originalOrder: [QueueItem] = []
    @ObservationIgnored private var isSeeking = false
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var consecutiveFailures = 0
    @ObservationIgnored private var isToppingUp = false
    @ObservationIgnored private var nowPlayingArtwork: (URL, UIImage)?

    private var defaults: UserDefaults { .standard }
    private var autoplayEnabled: Bool { defaults.object(forKey: "autoplay") as? Bool ?? true }
    private var spatialEnabled: Bool { defaults.object(forKey: "spatialAudio") as? Bool ?? true }

    var current: QueueItem? {
        guard let i = currentIndex, queue.indices.contains(i) else { return nil }
        return queue[i]
    }

    var upNext: [QueueItem] {
        guard let i = currentIndex, i + 1 < queue.count else { return [] }
        return Array(queue[(i + 1)...])
    }

    init() {
        configureRemoteCommands()
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isSeeking else { return }
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                if let d = self.player.currentItem?.duration.seconds, d.isFinite { self.duration = d }
            }
        }
        interruptionObserver = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { self?.handleInterruption(note) }
        }
    }

    // MARK: - Queue

    func play(_ items: [QueueItem], startAt index: Int = 0, shuffled: Bool = false) {
        guard !items.isEmpty else { return }
        originalOrder = items
        if shuffled {
            var rest = items
            let first = rest.remove(at: min(index, rest.count - 1))
            queue = [first] + rest.shuffled()
            shuffle = true
            load(index: 0)
        } else {
            queue = items
            shuffle = false
            load(index: min(index, items.count - 1))
        }
    }

    func playNext(_ item: QueueItem) {
        guard let i = currentIndex else { play([item]); return }
        queue.insert(item, at: i + 1)
        originalOrder.append(item)
    }

    func addToQueue(_ item: QueueItem) {
        guard currentIndex != nil else { play([item]); return }
        queue.append(item)
        originalOrder.append(item)
    }

    /// Plays a song and fills the queue with its YouTube Music radio, like tapping a song in YT Music.
    func playRadio(from song: OnlineSong) {
        play([song.queueItem])
        Task { await appendRadio(seedVideoID: song.videoID) }
    }

    /// Plays an album, playlist or mix from YouTube Music.
    func playCollection(_ collection: OnlineCollection, shuffled: Bool = false) {
        isLoading = true
        Task {
            do {
                let songs = try await InnerTube.shared.watchQueue(playlistID: collection.playlistID)
                guard !songs.isEmpty else { throw InnerTube.Failure.badResponse }
                play(songs.map(\.queueItem), shuffled: shuffled)
            } catch {
                isLoading = false
                errorMessage = "No se pudo abrir «\(collection.title)»: \(error.localizedDescription)"
            }
        }
    }

    private func appendRadio(seedVideoID: String) async {
        guard let songs = try? await InnerTube.shared.watchQueue(videoID: seedVideoID) else { return }
        let existing = Set(queue.compactMap(\.videoID))
        let fresh = songs.filter { !existing.contains($0.videoID) }.map(\.queueItem)
        queue.append(contentsOf: fresh)
        originalOrder.append(contentsOf: fresh)
        prefetchNext()   // la radio llega después de la primera canción: preparar ya las siguientes
    }

    /// Keeps the queue going with related songs when it is about to run out.
    private func topUpIfNeeded() {
        guard autoplayEnabled, repeatMode == .off, !isToppingUp,
              let i = currentIndex, queue.count - i <= 2,
              let seed = queue.last?.videoID ?? current?.videoID else { return }
        isToppingUp = true
        Task {
            await appendRadio(seedVideoID: seed)
            isToppingUp = false
        }
    }

    func jump(to item: QueueItem) {
        if let i = queue.firstIndex(of: item) { load(index: i) }
    }

    func removeFromUpNext(at offsets: IndexSet) {
        guard let i = currentIndex else { return }
        let absolute = IndexSet(offsets.map { $0 + i + 1 })
        let removed = absolute.map { queue[$0] }
        queue.remove(atOffsets: absolute)
        originalOrder.removeAll { removed.contains($0) }
    }

    func moveUpNext(from source: IndexSet, to destination: Int) {
        guard let i = currentIndex else { return }
        queue.move(fromOffsets: IndexSet(source.map { $0 + i + 1 }), toOffset: destination + i + 1)
    }

    func toggleShuffle() {
        guard let cur = current else { shuffle.toggle(); return }
        shuffle.toggle()
        if shuffle {
            let rest = queue.filter { $0 != cur }.shuffled()
            queue = [cur] + rest
            currentIndex = 0
        } else {
            queue = originalOrder
            currentIndex = queue.firstIndex(of: cur) ?? 0
        }
    }

    func cycleRepeat() {
        let all = RepeatMode.allCases
        repeatMode = all[(all.firstIndex(of: repeatMode)! + 1) % all.count]
    }

    // MARK: - Transport

    func togglePlayPause() { isPlaying ? pause() : resume() }

    func resume() {
        guard current != nil else { return }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func pause() {
        player.pause()
        isPlaying = false
        updateNowPlaying()
    }

    func next() {
        guard let i = currentIndex else { return }
        if i + 1 < queue.count {
            load(index: i + 1)
        } else if repeatMode == .all, !queue.isEmpty {
            load(index: 0)
        } else if autoplayEnabled, let seed = current?.videoID {
            Task {
                await appendRadio(seedVideoID: seed)
                if i + 1 < queue.count { load(index: i + 1) } else { pause() }
            }
        } else {
            pause()
            seek(to: 0)
        }
    }

    func previous() {
        guard let i = currentIndex else { return }
        if currentTime > 3 || i == 0 {
            seek(to: 0)
        } else {
            load(index: i - 1)
        }
    }

    func seek(to seconds: Double) {
        isSeeking = true
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                self?.isSeeking = false
                self?.updateNowPlaying()
            }
        }
    }

    // MARK: - Sleep timer

    func setSleepTimer(minutes: Int?) {
        sleepTask?.cancel()
        guard let minutes else { sleepTimerEnd = nil; return }
        let end = Date.now.addingTimeInterval(TimeInterval(minutes * 60))
        sleepTimerEnd = end
        sleepTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Double(minutes * 60)))
            guard !Task.isCancelled else { return }
            self?.pause()
            self?.sleepTimerEnd = nil
        }
    }

    // MARK: - Private

    private func load(index: Int, isRetry: Bool = false) {
        guard queue.indices.contains(index) else { return }
        loadGeneration += 1
        let generation = loadGeneration
        currentIndex = index
        let item = queue[index]
        player.pause()
        currentTime = 0
        duration = 0
        qualityLabel = nil
        if !isRetry, let trackID = item.trackID { onTrackStarted?(trackID) }
        updateNowPlaying()

        switch item.source {
        case .file(let url):
            isLoading = false
            qualityLabel = Self.fileLabel(url)
            start(AVPlayerItem(url: url), for: item, generation: generation)
            prefetchNext()
        case .youtube(let videoID):
            isLoading = true
            if !isRetry { Task.detached(priority: .utility) { await InnerTube.shared.recordPlay(videoID) } }
            Task {
                do {
                    let stream = try await StreamResolver.shared.resolve(videoID: videoID)
                    guard generation == self.loadGeneration else { return }
                    self.qualityLabel = stream.label
                    let asset = stream.headers.map { AVURLAsset(url: stream.url, options: ["AVURLAssetHTTPHeaderFieldsKey": $0]) }
                        ?? AVURLAsset(url: stream.url)
                    self.start(AVPlayerItem(asset: asset), for: item, generation: generation)
                    self.prefetchNext()   // en cuanto esta tiene enlace, sin esperar a que suene
                } catch {
                    guard generation == self.loadGeneration else { return }
                    self.failed(item, error: error)
                }
            }
        }
        topUpIfNeeded()
    }

    private func start(_ playerItem: AVPlayerItem, for item: QueueItem, generation: Int) {
        playerItem.allowedAudioSpatializationFormats = spatialEnabled ? .monoStereoAndMultichannel : .monoAndStereo
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: playerItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.trackEnded() }
        }
        statusObservation = playerItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            let status = observed.status
            let error = observed.error
            Task { @MainActor in
                guard let self, generation == self.loadGeneration else { return }
                switch status {
                case .readyToPlay:
                    self.isLoading = false
                    self.consecutiveFailures = 0
                    if observed.duration.seconds.isFinite { self.duration = observed.duration.seconds }
                    self.updateNowPlaying()
                case .failed:
                    self.failed(item, error: error ?? URLError(.cannotLoadFromNetwork))
                default: break
                }
            }
        }
        // Empezar en cuanto haya un poco de audio en vez de esperar a llenar el búfer.
        player.automaticallyWaitsToMinimizeStalling = false
        player.replaceCurrentItem(with: playerItem)
        resume()
    }

    private func failed(_ item: QueueItem, error: Error) {
        // Stream links expire after a few hours: resolve once more before giving up.
        if let videoID = item.videoID, consecutiveFailures == 0 {
            consecutiveFailures = 1
            Task {
                await StreamResolver.shared.invalidate(videoID)
                if let i = queue.firstIndex(of: item) { load(index: i, isRetry: true) }
            }
            return
        }
        isLoading = false
        consecutiveFailures += 1
        errorMessage = "No se pudo reproducir «\(item.title)». \(error.localizedDescription)"
        if consecutiveFailures < 4, let i = queue.firstIndex(of: item), i + 1 < queue.count {
            load(index: i + 1)
        } else {
            pause()
        }
    }

    /// Deja listos los enlaces de las 2 siguientes canciones de YouTube (una tras otra, para no quitarle red a la actual).
    /// Lo ya resuelto o en curso no se repite: StreamResolver lo reutiliza.
    private func prefetchNext() {
        guard !DataSaver.active, let i = currentIndex else { return }   // ahorro de datos: nada por adelantado
        let ids = queue.dropFirst(i + 1).prefix(2).compactMap(\.videoID)
        guard !ids.isEmpty else { return }
        Task.detached(priority: .utility) {
            for id in ids { _ = try? await StreamResolver.shared.resolve(videoID: id) }
        }
    }

    private static func fileLabel(_ url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "flac": return "FLAC · Lossless"
        case "wav", "aif", "aiff": return "PCM · Lossless"
        case "alac": return "ALAC · Lossless"
        default: return url.pathExtension.uppercased()
        }
    }

    private func trackEnded() {
        if repeatMode == .one {
            seek(to: 0)
            resume()
        } else {
            next()
        }
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            isPlaying = false
            updateNowPlaying()
        case .ended:
            if let optRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
               AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) {
                resume()
            }
        @unknown default: break
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in self?.resume(); return .success }
        center.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlayPause(); return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(to: e.positionTime)
            return .success
        }
    }

    private func updateNowPlaying() {
        guard let item = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPMediaItemPropertyAlbumTitle: item.album,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        var image: UIImage?
        if let data = item.artwork { image = UIImage(data: data) }
        else if let url = item.artworkURL {
            if let cached = nowPlayingArtwork, cached.0 == url {
                image = cached.1
            } else {
                Task {
                    guard let (data, _) = try? await URLSession.shared.data(from: url), let img = UIImage(data: data) else { return }
                    self.nowPlayingArtwork = (url, img)
                    if self.current?.artworkURL == url { self.updateNowPlaying() }
                }
            }
        }
        if let image {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
