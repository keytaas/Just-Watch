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
    /// Cabeceras que pide el enlace (el camino rápido usa el agente de la app de YouTube).
    var headers: [String: String]? = nil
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
        // Fuera los enlaces HE-AAC (itag 139) guardados de antes: ver `heAAC`.
        cache = saved.filter { $0.value.expires > Date() && !Self.heAAC($0.value.url) }
    }

    func resolve(videoID: String) async throws -> ResolvedStream {
        // El modo de ahorro de datos (datos móviles o el interruptor) fuerza la calidad baja; cada calidad tiene su caché.
        let saver = DataSaver.active
        let key = saver ? videoID + "#ahorro" : videoID
        if let hit = cache[key], hit.expires > Date() { return hit }
        if let running = inFlight[key] { return try await running.value }

        let preference: AudioQualityPreference = saver
            ? .dataSaver
            : .best
        let skipFast = fastFailed.contains(videoID)
        let task = Task { try await Self.race(videoID: videoID, preference: preference, fast: !skipFast) }
        inFlight[key] = task
        defer { inFlight[key] = nil }
        let resolved = try await task.value
        cache[key] = resolved
        save()
        return resolved
    }

    /// Canciones cuyo enlace rápido no sonó: la próxima vez, por el camino normal.
    private var fastFailed = Set<String>()

    func invalidate(_ videoID: String) {
        if cache[videoID]?.headers != nil || cache[videoID + "#ahorro"]?.headers != nil { fastFailed.insert(videoID) }
        cache[videoID] = nil
        cache[videoID + "#ahorro"] = nil
        save()
    }

    /// Antes tardaba 10-15 s en una canción nueva (YouTubeKit prueba sus métodos uno tras otro).
    /// Ahora corren a la vez: la API del reproductor de YouTube (camino rápido, un solo viaje), la extracción local
    /// y el servidor remoto de YouTubeKit. Gana el primero que da un enlace que suena.
    private static func race(videoID: String, preference: AudioQualityPreference, fast: Bool) async throws -> ResolvedStream {
        try await withThrowingTaskGroup(of: ResolvedStream?.self) { group in
            if fast { group.addTask { try? await fastPath(videoID: videoID, preference: preference) } }
            group.addTask { try? await extract(videoID: videoID, preference: preference, methods: [.local]) }
            group.addTask {
                try? await Task.sleep(for: .milliseconds(800))   // el remoto, un poco después, por si el local basta
                return try? await extract(videoID: videoID, preference: preference, methods: [.remote])
            }
            for try await r in group {
                if let r { group.cancelAll(); return r }
            }
            throw URLError(.cannotDecodeContentData)
        }
    }

    /// El AAC de 48 kbps de YouTube (itag 139) es HE-AAC: AVPlayer cree que dura el doble (la canción acaba a la mitad
    /// de la barra y se queda en silencio sin pasar a la siguiente). Se usa siempre el AAC normal (itag 140).
    static func heAAC(_ url: URL) -> Bool {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "itag" && $0.value == "139" } ?? false
    }

    private static let vrAgent = "com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip"

    /// Camino rápido: el cliente de YouTube para visores (no cifra los enlaces). Se comprueba que el enlace responde.
    private static func fastPath(videoID: String, preference: AudioQualityPreference) async throws -> ResolvedStream? {
        var req = URLRequest(url: URL(string: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 8
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(vrAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("28", forHTTPHeaderField: "X-YouTube-Client-Name")
        req.setValue("1.65.10", forHTTPHeaderField: "X-YouTube-Client-Version")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "videoId": videoID,
            "contentCheckOk": true, "racyCheckOk": true,
            "context": ["client": ["clientName": "ANDROID_VR", "clientVersion": "1.65.10", "deviceMake": "Oculus", "deviceModel": "Quest 3",
                                   "androidSdkVersion": 32, "osName": "Android", "osVersion": "12L", "userAgent": vrAgent,
                                   "hl": "es", "gl": "US"]],
        ])
        let (data, _) = try await URLSession.shared.data(for: req)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              (json["playabilityStatus"] as? [String: Any])?["status"] as? String == "OK",
              let formats = (json["streamingData"] as? [String: Any])?["adaptiveFormats"] as? [[String: Any]] else { return nil }
        // AAC (audio/mp4): el que AVPlayer abre sin problemas.
        let aac = formats.filter { ($0["mimeType"] as? String)?.hasPrefix("audio/mp4") == true && $0["url"] != nil && ($0["itag"] as? Int) != 139 }
        let sorted = aac.sorted { (($0["bitrate"] as? Int) ?? 0) < (($1["bitrate"] as? Int) ?? 0) }
        guard let f = preference == .dataSaver ? sorted.first : sorted.last,
              let s = f["url"] as? String, let url = URL(string: s) else { return nil }
        // ¿Responde? (un byte, con el mismo agente)
        var probe = URLRequest(url: url)
        probe.timeoutInterval = 5
        probe.setValue(vrAgent, forHTTPHeaderField: "User-Agent")
        probe.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        let (_, resp) = try await URLSession.shared.data(for: probe)
        guard let code = (resp as? HTTPURLResponse)?.statusCode, (200..<300).contains(code) else { return nil }
        let kbps = ((f["bitrate"] as? Int) ?? 0) / 1000
        return ResolvedStream(url: url, label: kbps > 0 ? "AAC · \(kbps) kbps" : "AAC", expires: expiry(of: url),
                              headers: ["User-Agent": vrAgent])
    }

    private static func extract(videoID: String, preference: AudioQualityPreference, methods: [YouTube.ExtractionMethod]) async throws -> ResolvedStream {
        let streams = try await YouTube(videoID: videoID, methods: methods).streams

        // AAC in .m4a plays everywhere through AVPlayer; other audio-only formats only if the device can decode them.
        let m4a = streams.filterAudioOnly().filter { $0.fileExtension == .m4a && !heAAC($0.url) }
        let audio = m4a.isEmpty ? streams.filterAudioOnly().filter { $0.isNativelyPlayable && !heAAC($0.url) } : m4a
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
