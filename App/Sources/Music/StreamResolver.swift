import Foundation
import YouTubeKit

enum AudioQualityPreference: String, CaseIterable, Identifiable {
    case best = "Máxima"
    case dataSaver = "Ahorro de datos"
    var id: String { rawValue }
}

struct ResolvedStream: Codable {
    let url: URL
    let label: String
    /// Cuándo deja de valer el enlace (YouTube lo dice en el parámetro `expire`).
    let expires: Date
}

/// Turns a YouTube video id into a playable audio URL, picking the best stream AVPlayer can decode.
///
/// Sacar el enlace tarda unos segundos (página del vídeo + código del reproductor), así que:
/// los enlaces se guardan en disco hasta que caducan (unas 6 h; solo texto, como mucho `maxEntries`),
/// y si la misma canción ya se está resolviendo (por ejemplo, la precarga) se espera a esa en vez de empezar otra.
actor StreamResolver {
    static let shared = StreamResolver()
    private static let maxEntries = 300
    private static let fileURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("audio-enlaces.json")

    private var cache: [String: ResolvedStream]
    private var inFlight: [String: Task<ResolvedStream, Error>] = [:]

    init() {
        let saved = (try? Data(contentsOf: Self.fileURL))
            .flatMap { try? JSONDecoder().decode([String: ResolvedStream].self, from: $0) } ?? [:]
        cache = saved.filter { $0.value.expires > Date() }
    }

    func resolve(videoID: String) async throws -> ResolvedStream {
        // El modo de ahorro de datos (datos móviles o el interruptor) fuerza la calidad baja; cada calidad tiene su caché.
        let saver = DataSaver.active
        let key = saver ? videoID + "#ahorro" : videoID
        if let hit = cache[key], hit.expires > Date() { return hit }
        if let running = inFlight[key] { return try await running.value }

        let preference: AudioQualityPreference = saver
            ? .dataSaver
            : AudioQualityPreference(rawValue: UserDefaults.standard.string(forKey: "audioQuality") ?? "") ?? .best
        let task = Task { try await Self.extract(videoID: videoID, preference: preference) }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let resolved = try await task.value
        cache[key] = resolved
        save()
        return resolved
    }

    func invalidate(_ videoID: String) {
        cache[videoID] = nil
        cache[videoID + "#ahorro"] = nil
        save()
    }

    private static func extract(videoID: String, preference: AudioQualityPreference) async throws -> ResolvedStream {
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
        // Sin comprobar el enlace antes (era una ida y vuelta más): si falla, MusicPlayer lo invalida y lo pide otra vez.
        return ResolvedStream(url: stream.url, label: label(for: stream), expires: expiry(of: stream.url))
    }

    /// `expire` del enlace menos 10 min de margen; si no lo trae, 4 h desde ahora.
    private static func expiry(of url: URL) -> Date {
        let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "expire" })?.value
        if let raw, let secs = TimeInterval(raw) { return Date(timeIntervalSince1970: secs - 600) }
        return Date().addingTimeInterval(4 * 3600)
    }

    /// Guarda solo los enlaces vigentes, los más recientes primero, hasta `maxEntries`.
    private func save() {
        let now = Date()
        let fresh = cache.filter { $0.value.expires > now }
            .sorted { $0.value.expires > $1.value.expires }
            .prefix(Self.maxEntries)
        cache = Dictionary(uniqueKeysWithValues: fresh.map { ($0.key, $0.value) })
        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: Self.fileURL, options: .atomic)
        }
    }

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
