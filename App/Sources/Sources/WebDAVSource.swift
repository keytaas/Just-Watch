import Foundation

/// Fuente WebDAV (también Put.io y TorBox, que ofrecen su nube por WebDAV).
/// Cada carpeta de primer nivel es una categoría y dentro se buscan vídeos.
final class WebDAVSource: MediaSource {
    let config: SourceConfig
    private let root: URL
    private let auth: String?
    private var cache: [String: [MediaItem]] = [:]

    static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "mkv", "avi", "webm", "ts", "m2ts", "wmv", "flv", "mpg", "mpeg", "3gp"]

    static func defaultServer(for kind: SourceKind) -> String? {
        switch kind {
        case .putio: "https://webdav.put.io"
        case .torbox: "https://webdav.torbox.app"
        default: nil
        }
    }

    init(config: SourceConfig, password: String) throws {
        var raw = config.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty, let d = Self.defaultServer(for: config.kind) { raw = d }
        if !raw.lowercased().hasPrefix("http") { raw = "https://" + raw }
        if !raw.hasSuffix("/") { raw += "/" }
        guard let url = URL(string: raw) else { throw SourceError.invalidURL }
        self.config = config
        self.root = url
        if !config.username.isEmpty || !password.isEmpty {
            auth = "Basic " + Data("\(config.username):\(password)".utf8).base64EncodedString()
        } else {
            auth = nil
        }
    }

    func playbackHeaders(for item: MediaItem) -> [String: String] {
        auth.map { ["Authorization": $0] } ?? [:]
    }

    // MARK: PROPFIND

    struct Entry { let url: URL; let name: String; let isFolder: Bool; let size: Int64 }

    private func list(_ url: URL) async throws -> [Entry] {
        var req = URLRequest(url: url)
        req.httpMethod = "PROPFIND"
        req.timeoutInterval = 40
        req.setValue("1", forHTTPHeaderField: "Depth")
        req.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        if let auth { req.setValue(auth, forHTTPHeaderField: "Authorization") }
        if let ua = config.extra["userAgent"] { req.setValue(ua, forHTTPHeaderField: "User-Agent") }
        req.httpBody = Data(#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:displayname/><d:resourcetype/><d:getcontentlength/></d:prop></d:propfind>"#.utf8)
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse {
            if http.statusCode == 401 || http.statusCode == 403 { throw SourceError.unauthorized }
            if !(200..<300).contains(http.statusCode) { throw SourceError.http(http.statusCode) }
        }
        let parser = PropfindParser()
        let xml = XMLParser(data: data)
        xml.shouldProcessNamespaces = true
        xml.delegate = parser
        guard xml.parse() else { throw SourceError.badResponse }
        let selfPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return parser.responses.compactMap { r in
            guard let full = URL(string: r.href, relativeTo: url)?.absoluteURL else { return nil }
            let path = full.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if path == selfPath { return nil }
            let name = r.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? (full.lastPathComponent.removingPercentEncoding ?? full.lastPathComponent)
            return Entry(url: full, name: name, isFolder: r.isCollection, size: r.length)
        }
    }

    private func isVideo(_ e: Entry) -> Bool {
        !e.isFolder && Self.videoExtensions.contains((e.name as NSString).pathExtension.lowercased())
    }

    private func item(_ e: Entry, category: String) -> MediaItem {
        let ext = (e.name as NSString).pathExtension.lowercased()
        return MediaItem(id: "\(config.id.uuidString):dav:\(e.url.path)", sourceID: config.id, remoteID: e.url.absoluteString,
                         kind: .movie, title: Self.cleanTitle(e.name), categoryID: category,
                         containerExtension: ext.isEmpty ? nil : ext, streamURL: e.url)
    }

    static func cleanTitle(_ file: String) -> String {
        var t = (file as NSString).deletingPathExtension
        t = t.replacingOccurrences(of: #"[._]+"#, with: " ", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s*[\[(][^\])]*[\])]\s*"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespaces).isEmpty ? file : t.trimmingCharacters(in: .whitespaces)
    }

    /// Recorre una carpeta (hasta 4 niveles) juntando vídeos.
    private func videos(under url: URL, category: String, depth: Int = 0) async throws -> [MediaItem] {
        let entries = try await list(url)
        var out = entries.filter(isVideo).map { item($0, category: category) }
        guard depth < 4, out.count < 2000 else { return out }
        for folder in entries where folder.isFolder {
            if let more = try? await videos(under: folder.url, category: category, depth: depth + 1) { out += more }
            if out.count >= 2000 { break }
        }
        return out
    }

    // MARK: MediaSource

    func validate() async throws -> AccountInfo? {
        _ = try await list(root)
        return nil
    }

    func categories(kind: MediaKind) async throws -> [MediaCategory] {
        guard kind == .movie else { return [] }
        let entries = try await list(root)
        var cats = entries.filter(\.isFolder).map {
            MediaCategory(sourceID: config.id, remoteID: $0.url.absoluteString, kind: .movie, name: $0.name)
        }
        if entries.contains(where: isVideo) {
            cats.insert(MediaCategory(sourceID: config.id, remoteID: root.absoluteString, kind: .movie, name: "\(config.name) (raíz)"), at: 0)
        }
        return cats
    }

    func items(in category: MediaCategory) async throws -> [MediaItem] {
        if let c = cache[category.remoteID] { return c }
        guard let url = URL(string: category.remoteID) else { return [] }
        let list = url == root
            ? try await self.list(root).filter(isVideo).map { item($0, category: category.remoteID) }
            : try await videos(under: url, category: category.remoteID)
        let sorted = list.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        cache[category.remoteID] = sorted
        return sorted
    }

    func detail(for item: MediaItem) async throws -> MediaDetail { MediaDetail(item: item) }

    func search(_ query: String) async throws -> [MediaItem] {
        cache.values.flatMap { $0 }.filter { $0.title.localizedStandardContains(query) }
    }
}

/// Lee la respuesta multistatus de PROPFIND.
private final class PropfindParser: NSObject, XMLParserDelegate {
    struct Response { var href = ""; var displayName: String?; var isCollection = false; var length: Int64 = 0 }
    var responses: [Response] = []
    private var current: Response?
    private var text = ""

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        let n = name.lowercased()
        if n == "response" { current = Response() }
        if n == "collection" { current?.isCollection = true }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name.lowercased() {
        case "href": current?.href = value
        case "displayname": current?.displayName = value
        case "getcontentlength": current?.length = Int64(value) ?? 0
        case "response": if let c = current { responses.append(c) }; current = nil
        default: break
        }
        text = ""
    }
}
