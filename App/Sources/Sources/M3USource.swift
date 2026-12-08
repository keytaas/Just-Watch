import Foundation

/// Fuente M3U / M3U8 (lista con #EXTINF y group-title).
final class M3USource: MediaSource {
    let config: SourceConfig
    private let url: URL
    private var entries: [MediaItem]?
    private var groups: [(name: String, kind: MediaKind)] = []

    init(config: SourceConfig) throws {
        let raw = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: raw), url.scheme?.hasPrefix("http") == true else { throw SourceError.invalidURL }
        self.config = config
        self.url = url
    }

    private func load() async throws -> [MediaItem] {
        if let entries { return entries }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue(config.extra["userAgent"] ?? "JustWatch/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw SourceError.http(http.statusCode)
        }
        let text = String(decoding: data, as: UTF8.self)
        guard text.contains("#EXTINF") else { throw SourceError.badResponse }
        let parsed = parse(text)
        entries = parsed
        return parsed
    }

    private static let attrRegex = try! NSRegularExpression(pattern: #"([A-Za-z0-9_-]+)="([^"]*)""#)

    private func parse(_ text: String) -> [MediaItem] {
        var result: [MediaItem] = []
        var seenGroups: [String: MediaKind] = [:]
        var order: [String] = []
        var pending: (title: String, attrs: [String: String])?
        var index = 0

        for rawLine in text.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTINF") {
                var attrs: [String: String] = [:]
                let ns = line as NSString
                for m in Self.attrRegex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                    attrs[ns.substring(with: m.range(at: 1)).lowercased()] = ns.substring(with: m.range(at: 2))
                }
                let afterAttrs = line.lastIndex(of: "\"").map { line[$0...] } ?? Substring(line)
                let title = afterAttrs.firstIndex(of: ",").map { String(afterAttrs[afterAttrs.index(after: $0)...]) } ?? ""
                pending = (title.trimmingCharacters(in: .whitespaces), attrs)
            } else if !line.isEmpty, !line.hasPrefix("#"), let p = pending, let streamURL = URL(string: line) {
                let kind = Self.guessKind(streamURL)
                let group = p.attrs["group-title"].flatMap { $0.isEmpty ? nil : $0 } ?? "Sin grupo"
                if seenGroups[group] == nil { seenGroups[group] = kind; order.append(group) }
                let groupKind = seenGroups[group] ?? kind
                let title = p.title.isEmpty ? (p.attrs["tvg-name"] ?? "Canal \(index + 1)") : p.title
                result.append(MediaItem(
                    id: "\(config.id.uuidString):m3u:\(index)",
                    sourceID: config.id,
                    remoteID: String(index),
                    kind: groupKind == .series ? .movie : groupKind,
                    title: title,
                    posterURL: J.url(p.attrs["tvg-logo"]),
                    categoryID: group,
                    containerExtension: streamURL.pathExtension.isEmpty ? nil : streamURL.pathExtension,
                    streamURL: streamURL))
                index += 1
                pending = nil
            }
        }
        groups = order.map { ($0, seenGroups[$0] == .series ? .movie : (seenGroups[$0] ?? .live)) }
        return result
    }

    private static func guessKind(_ url: URL) -> MediaKind {
        let path = url.path.lowercased()
        if path.contains("/movie/") { return .movie }
        if path.contains("/series/") { return .series }
        if ["mp4", "mkv", "avi", "mov", "m4v", "webm"].contains(url.pathExtension.lowercased()) { return .movie }
        return .live
    }

    func validate() async throws -> AccountInfo? {
        _ = try await load()
        return nil
    }

    func categories(kind: MediaKind) async throws -> [MediaCategory] {
        _ = try await load()
        return groups.filter { $0.kind == kind }.map {
            MediaCategory(sourceID: config.id, remoteID: $0.name, kind: kind, name: $0.name)
        }
    }

    func items(in category: MediaCategory) async throws -> [MediaItem] {
        try await load().filter { $0.categoryID == category.remoteID }
    }

    func detail(for item: MediaItem) async throws -> MediaDetail { MediaDetail(item: item) }

    func search(_ query: String) async throws -> [MediaItem] {
        try await load().filter { $0.title.localizedStandardContains(query) }
    }
}
