import UIKit
import WidgetKit

/// Escribe «Continuar viendo» para el widget de la pantalla de inicio (si la firma conserva el App Group).
@MainActor
enum ContinueWidgetWriter {
    private static var pending: Task<Void, Never>?

    /// FNV-1a: el mismo número en cada arranque (hashValue cambia).
    private static func stableHash(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 36)
    }

    static func update(_ progress: [ProgressEntry], hideAdult: (ProgressEntry) -> Bool) {
        pending?.cancel()
        let list = progress.filter { $0.item.kind != .live && $0.fraction > 0.02 && $0.fraction < 0.95 && !hideAdult($0) }
            .sorted { $0.updatedAt > $1.updatedAt }.prefix(3)
        let items = list.map { e in (e.key, e.title, e.subtitle, e.fraction, e.item.posterURL) }
        pending = Task {
            try? await Task.sleep(for: .seconds(2))   // agrupa cambios seguidos
            guard !Task.isCancelled, let folder = ContinueSnapshot.folder else { return }
            var entries: [ContinueSnapshot.Entry] = []
            for (key, title, sub, frac, poster) in items {
                let name = "p-\(stableHash(key)).jpg"
                let dest = folder.appendingPathComponent(name)
                var has = FileManager.default.fileExists(atPath: dest.path)
                if !has, let poster, let (data, _) = try? await URLSession.shared.data(from: poster),
                   let img = UIImage(data: data), let small = img.preparingThumbnail(of: CGSize(width: 200, height: 300)),
                   let jpg = small.jpegData(compressionQuality: 0.8) {
                    has = (try? jpg.write(to: dest)) != nil
                }
                entries.append(.init(id: key, title: title, subtitle: sub, progress: frac, poster: has ? name : nil))
            }
            // Portadas que ya no se usan.
            let keep = Set(entries.compactMap(\.poster))
            for f in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where f.hasPrefix("p-") && !keep.contains(f) {
                try? FileManager.default.removeItem(at: folder.appendingPathComponent(f))
            }
            if let data = try? JSONEncoder().encode(ContinueSnapshot(entries: entries, updated: .now)), let file = ContinueSnapshot.file {
                try? data.write(to: file, options: .atomic)
                WidgetCenter.shared.reloadTimelines(ofKind: "ContinueWidget")
            }
        }
    }
}
