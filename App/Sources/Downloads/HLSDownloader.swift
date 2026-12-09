import Foundation
import CommonCrypto

/// Descarga de vídeos HLS (.m3u8): elige la mejor calidad, baja los segmentos (descifrando AES-128)
/// y los une en un solo archivo. Sin EXT-X-MAP el resultado es MPEG-TS (.ts); con EXT-X-MAP, MP4 fragmentado.
enum HLSDownloader {
    struct Segment { let url: URL; let seq: UInt64; let keyURL: URL?; let iv: Data? }
    struct Media { var initURL: URL?; var segments: [Segment] = [] }
    struct Output { let file: URL; let isTS: Bool }

    enum Failure: LocalizedError {
        case msg(String)
        var errorDescription: String? { if case .msg(let s) = self { return s }; return nil }
    }

    static func looksLikeHLS(_ url: URL) -> Bool {
        let p = url.path.lowercased()
        return p.hasSuffix(".m3u8") || p.contains("/m3u8/") || p.hasSuffix("/m3u8")
    }

    static func isPlaylist(_ data: Data) -> Bool {
        var d = data.prefix(64)
        if d.starts(with: [0xEF, 0xBB, 0xBF]) { d = d.dropFirst(3) }
        let trimmed = d.drop(while: { $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 })
        return trimmed.starts(with: Array("#EXTM3U".utf8))
    }

    /// Devuelve un error si el archivo es una lista, una página o texto en vez de vídeo.
    static func validateVideo(at url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "No se pudo leer el archivo descargado." }
        defer { try? h.close() }
        return validateHead((try? h.read(upToCount: 512)) ?? Data())
    }

    /// Lo mismo, sobre los primeros bytes.
    static func validateHead(_ head: Data) -> String? {
        if head.isEmpty { return "El archivo descargado está vacío." }
        if isPlaylist(head) { return "Se descargó la lista HLS en vez del vídeo." }
        let b = [UInt8](head)
        let isTS = b[0] == 0x47 && (b.count < 189 || b[188] == 0x47)
        let box = b.count >= 8 ? String(bytes: b[4..<8], encoding: .ascii) ?? "" : ""
        let isMP4 = ["ftyp", "styp", "moof", "mdat", "free", "wide", "moov"].contains(box)
        let isMKV = b.starts(with: [0x1A, 0x45, 0xDF, 0xA3])
        if isTS || isMP4 || isMKV || b.starts(with: Array("RIFF".utf8)) || b.starts(with: Array("FLV".utf8)) { return nil }
        let printable = b.filter { ($0 >= 0x20 && $0 < 0x7F) || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }.count
        if printable * 10 >= b.count * 9 {
            let snippet = String(decoding: b.prefix(80), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return "El servidor devolvió texto en vez de vídeo: «\(snippet)…»"
        }
        return nil
    }

    // MARK: Probar un servidor

    /// Lee como mucho `limit` bytes del principio de una URL sin bajar el archivo entero.
    static func head(_ url: URL, headers: [String: String], limit: Int) async throws -> Data {
        var req = URLRequest(url: url, timeoutInterval: 15)
        headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
        guard (200..<300).contains(code) else { bytes.task.cancel(); throw Failure.msg("respondió \(code)") }
        var out = Data()
        out.reserveCapacity(min(limit, 64 * 1024))
        for try await b in bytes {
            out.append(b)
            if out.count >= limit { break }
        }
        bytes.task.cancel()
        return out
    }

    /// ¿Este servidor da vídeo de verdad? Mira el principio del archivo o, si es HLS, el de su primer trozo.
    /// Devuelve nil si vale, o el motivo si no.
    static func probe(_ url: URL, headers: [String: String]) async -> String? {
        do {
            var data = try await head(url, headers: headers, limit: 2048)
            guard isPlaylist(data) else { return validateHead(data.prefix(512)) }
            var playlistURL = url
            data = try await head(url, headers: headers, limit: 4 * 1024 * 1024)
            var text = String(decoding: data, as: UTF8.self)
            for _ in 0..<3 {
                guard let v = bestVariant(text, base: playlistURL) else { break }
                text = String(decoding: try await head(v, headers: headers, limit: 4 * 1024 * 1024), as: UTF8.self)
                playlistURL = v
            }
            let media = try parseMedia(text, base: playlistURL)
            let first = media.segments[0]
            let seg = try await head(media.initURL ?? first.url, headers: headers, limit: 512)
            // Un trozo cifrado es binario sin firma: basta con que no sea texto.
            if first.keyURL != nil && media.initURL == nil {
                return isPlaylist(seg) || seg.allSatisfy({ ($0 >= 0x20 && $0 < 0x7F) || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) ? "el trozo es texto" : nil
            }
            return validateHead(seg)
        } catch {
            return error.localizedDescription
        }
    }

    // MARK: Lista

    static func attrs(_ s: Substring) -> [String: String] {
        var out: [String: String] = [:]
        var rest = s
        while let eq = rest.firstIndex(of: "=") {
            let key = rest[..<eq].trimmingCharacters(in: CharacterSet(charactersIn: ", ")).uppercased()
            rest = rest[rest.index(after: eq)...]
            var val: Substring
            if rest.first == "\"" {
                rest = rest.dropFirst()
                let end = rest.firstIndex(of: "\"") ?? rest.endIndex
                val = rest[..<end]
                rest = end < rest.endIndex ? rest[rest.index(after: end)...] : ""
            } else {
                let end = rest.firstIndex(of: ",") ?? rest.endIndex
                val = rest[..<end]
                rest = rest[end...]
            }
            rest = rest.drop(while: { $0 == "," })
            out[key] = String(val).trimmingCharacters(in: .whitespaces)
        }
        return out
    }

    static func lines(_ text: String) -> [Substring] {
        text.split(whereSeparator: \.isNewline).map { Substring($0.trimmingCharacters(in: .whitespaces)) }
    }

    static func bestVariant(_ text: String, base: URL) -> URL? {
        var best: (Int, URL)?
        var pending: Int?
        for line in lines(text) {
            if line.hasPrefix("#EXT-X-STREAM-INF:") {
                let a = attrs(line.dropFirst("#EXT-X-STREAM-INF:".count))
                pending = Int(a["BANDWIDTH"] ?? a["AVERAGE-BANDWIDTH"] ?? "") ?? 0
            } else if !line.isEmpty && !line.hasPrefix("#"), let bw = pending {
                pending = nil
                if let u = URL(string: String(line), relativeTo: base)?.absoluteURL, best == nil || bw > best!.0 { best = (bw, u) }
            }
        }
        return best?.1
    }

    static func parseMedia(_ text: String, base: URL) throws -> Media {
        var m = Media()
        var seq: UInt64 = 0
        var keyURL: URL?
        var iv: Data?
        for line in lines(text) {
            if line.hasPrefix("#EXT-X-MEDIA-SEQUENCE:") {
                seq = UInt64(line.dropFirst("#EXT-X-MEDIA-SEQUENCE:".count)) ?? 0
            } else if line.hasPrefix("#EXT-X-KEY:") {
                let a = attrs(line.dropFirst("#EXT-X-KEY:".count))
                switch (a["METHOD"] ?? "NONE").uppercased() {
                case "NONE": keyURL = nil; iv = nil
                case "AES-128":
                    guard let uri = a["URI"], let u = URL(string: uri, relativeTo: base)?.absoluteURL else {
                        throw Failure.msg("La clave AES-128 del vídeo no trae URI.")
                    }
                    keyURL = u
                    iv = a["IV"].flatMap(hexIV)
                case let other: throw Failure.msg("Este vídeo usa cifrado \(other) (DRM) y no se puede descargar.")
                }
            } else if line.hasPrefix("#EXT-X-MAP:") {
                if let uri = attrs(line.dropFirst("#EXT-X-MAP:".count))["URI"] { m.initURL = URL(string: uri, relativeTo: base)?.absoluteURL }
            } else if !line.isEmpty && !line.hasPrefix("#"), let u = URL(string: String(line), relativeTo: base)?.absoluteURL {
                m.segments.append(Segment(url: u, seq: seq, keyURL: keyURL, iv: iv))
                seq += 1
            }
        }
        if m.segments.isEmpty { throw Failure.msg("La lista HLS no tiene segmentos.") }
        return m
    }

    static func hexIV(_ s: String) -> Data? {
        var h = s.lowercased()
        if h.hasPrefix("0x") { h.removeFirst(2) }
        h = String(repeating: "0", count: max(0, 32 - h.count)) + h
        var d = Data()
        var i = h.startIndex
        while i < h.endIndex {
            let j = h.index(i, offsetBy: 2)
            guard let b = UInt8(h[i..<j], radix: 16) else { return nil }
            d.append(b)
            i = j
        }
        return d.count == 16 ? d : nil
    }

    static func seqIV(_ seq: UInt64) -> Data {
        var d = Data(count: 8)
        var be = seq.bigEndian
        d.append(Data(bytes: &be, count: 8))
        return d
    }

    static func decrypt(_ data: Data, key: Data, iv: Data) throws -> Data {
        guard key.count == 16 else { throw Failure.msg("La clave AES del vídeo no mide 16 bytes.") }
        var out = Data(count: data.count + kCCBlockSizeAES128)
        var moved = 0
        let outCount = out.count
        let status = out.withUnsafeMutableBytes { o in
            data.withUnsafeBytes { d in
                key.withUnsafeBytes { k in
                    iv.withUnsafeBytes { v in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                                k.baseAddress, key.count, v.baseAddress, d.baseAddress, data.count,
                                o.baseAddress, outCount, &moved)
                    }
                }
            }
        }
        guard status == kCCSuccess else { throw Failure.msg("No se pudo descifrar un segmento del vídeo.") }
        return out.prefix(moved)
    }

    // MARK: Descarga

    static func get(_ url: URL, headers: [String: String]) async throws -> Data {
        var last = ""
        for _ in 0..<3 {
            var req = URLRequest(url: url)
            headers.forEach { req.setValue($0.value, forHTTPHeaderField: $0.key) }
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                if (200..<300).contains(code) { return data }
                last = "respondió \(code)"
            } catch {
                last = error.localizedDescription
            }
        }
        throw Failure.msg("No se pudo bajar un trozo del vídeo: \(last)")
    }

    /// Baja todo a un archivo temporal. `progress(hechos, total)`; `cancelled()` corta la descarga.
    static func download(url: URL, headers: [String: String], firstPlaylist: Data? = nil,
                         progress: @escaping @Sendable (Int, Int) async -> Void,
                         cancelled: @escaping @Sendable () async -> Bool) async throws -> Output? {
        var playlistURL = url
        let first: Data
        if let f = firstPlaylist { first = f } else { first = try await get(url, headers: headers) }
        var text = String(decoding: first, as: UTF8.self)
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else {
            throw Failure.msg("El servidor no devolvió una lista HLS válida.")
        }
        for _ in 0..<3 {
            guard let v = bestVariant(text, base: playlistURL) else { break }
            text = String(decoding: try await get(v, headers: headers), as: UTF8.self)
            playlistURL = v
        }
        let media = try parseMedia(text, base: playlistURL)
        var keys: [URL: Data] = [:]
        for s in media.segments { if let k = s.keyURL, keys[k] == nil { keys[k] = try await get(k, headers: headers) } }

        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        let out = try FileHandle(forWritingTo: tmp)
        var ok = false
        defer { try? out.close(); if !ok { try? FileManager.default.removeItem(at: tmp) } }
        if let i = media.initURL { try out.write(contentsOf: try await get(i, headers: headers)) }

        // De 4 en 4 a la vez, escritos en orden.
        let total = media.segments.count
        var done = 0
        for start in stride(from: 0, to: total, by: 4) {
            if await cancelled() { return nil }
            let batch = Array(media.segments[start..<min(start + 4, total)])
            let datas = try await withThrowingTaskGroup(of: (Int, Data).self) { group in
                for (i, s) in batch.enumerated() {
                    let key = s.keyURL.flatMap { keys[$0] }
                    group.addTask {
                        let d = try await get(s.url, headers: headers)
                        guard let key else { return (i, d) }
                        return (i, try decrypt(d, key: key, iv: s.iv ?? seqIV(s.seq)))
                    }
                }
                var r = [Data](repeating: Data(), count: batch.count)
                for try await (i, d) in group { r[i] = d }
                return r
            }
            for d in datas { try out.write(contentsOf: d) }
            done += batch.count
            await progress(done, total)
        }
        try out.close()
        if let e = validateVideo(at: tmp) { throw Failure.msg(e) }
        ok = true
        return Output(file: tmp, isTS: media.initURL == nil)
    }
}
