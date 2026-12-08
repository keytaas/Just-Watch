import UIKit

/// Descarga y cachea pósters (memoria + disco).
actor ImageLoader {
    static let shared = ImageLoader()

    private let memory = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = URLCache(memoryCapacity: 40_000_000, diskCapacity: 400_000_000)
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.timeoutIntervalForRequest = 20
        session = URLSession(configuration: cfg)
        memory.countLimit = 400
        memory.totalCostLimit = 300_000_000
    }

    /// `maxWidth`: para páginas de manga, se escala solo por ancho (conserva tiras largas).
    func image(for url: URL, maxWidth: CGFloat? = nil, headers: [String: String] = [:]) async -> UIImage? {
        if let cached = memory.object(forKey: url as NSURL) { return cached }
        if let task = inFlight[url] { return await task.value }
        let session = self.session
        let task = Task<UIImage?, Never> {
            var request = URLRequest(url: url)
            for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
            guard let result = try? await session.data(for: request), let image = UIImage(data: result.0) else { return nil }
            let target: CGSize
            if let maxWidth {
                let scale = min(1, maxWidth / max(image.size.width, 1))
                target = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            } else {
                target = Self.targetSize(for: image.size)
            }
            return image.preparingThumbnail(of: target) ?? image
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { memory.setObject(image, forKey: url as NSURL, cost: Int(image.size.width * image.size.height * image.scale * image.scale * 4)) }
        return image
    }

    func clear() {
        memory.removeAllObjects()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    private static func targetSize(for size: CGSize) -> CGSize {
        let maxSide: CGFloat = 900
        let scale = min(1, maxSide / max(size.width, size.height, 1))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}
