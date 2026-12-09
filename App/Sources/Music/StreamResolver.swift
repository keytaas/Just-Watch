import Foundation
import YouTubeKit

enum AudioQualityPreference: String, CaseIterable, Identifiable {
    case best = "Máxima"
    case dataSaver = "Ahorro de datos"
    var id: String { rawValue }
}

struct ResolvedStream {
    let url: URL
    let label: String
    let resolvedAt: Date
}

/// Turns a YouTube video id into a playable audio URL, picking the best stream AVPlayer can decode.
actor StreamResolver {
    static let shared = StreamResolver()
    private var cache: [String: ResolvedStream] = [:]
    /// Resoluciones en curso: si la precarga ya está buscando esta canción, se espera a esa en vez de empezar otra.
    private var inFlight: [String: Task<ResolvedStream, Error>] = [:]

    func resolve(videoID: String) async throws -> ResolvedStream {
        if let hit = cache[videoID], Date().timeIntervalSince(hit.resolvedAt) < 4 * 3600 { return hit }
        if let running = inFlight[videoID] { return try await running.value }
        let task = Task { try await Self.fetch(videoID: videoID) }
        inFlight[videoID] = task
        defer { inFlight[videoID] = nil }
        let resolved = try await task.value
        cache[videoID] = resolved
        return resolved
    }

    private static func fetch(videoID: String) async throws -> ResolvedStream {
        let preference = AudioQualityPreference(rawValue: UserDefaults.standard.string(forKey: "audioQuality") ?? "") ?? .best
        let streams = try await YouTube(videoID: videoID, methods: [.local, .remote]).streams

        // AAC in .m4a plays everywhere through AVPlayer; other audio-only formats only if the device can decode them.
        let m4a = streams.filterAudioOnly().filter { $0.fileExtension == .m4a }
        let audio = m4a.isEmpty ? streams.filterAudioOnly().filter { $0.isNativelyPlayable } : m4a
        let chosen: YouTubeKit.Stream?
        switch preference {
        case .best: chosen = audio.highestAudioBitrateStream()
        case .dataSaver: chosen = audio.lowestAudioBitrateStream()
        }
        let stream: YouTubeKit.Stream
        if let chosen {
            stream = chosen
        } else if let muxed = streams.filterVideoAndAudio().filter({ $0.isNativelyPlayable }).lowestResolutionStream() {
            stream = muxed
        } else {
            throw URLError(.cannotDecodeContentData)
        }
        try await stream.waitUntilAvailable()
        return ResolvedStream(url: stream.url, label: Self.label(for: stream), resolvedAt: Date())
    }

    func invalidate(_ videoID: String) { cache[videoID] = nil }

    private static func label(for stream: YouTubeKit.Stream) -> String {
        let codec: String
        switch stream.fileExtension {
        case .m4a, .mp4: codec = "AAC"
        default: codec = stream.fileExtension.rawValue.uppercased()
        }
        if let bps = stream.averageBitrate ?? stream.bitrate, bps > 0 {
            return "\(codec) · \(Int((Double(bps) / 1000).rounded())) kbps"
        }
        return codec
    }
}
