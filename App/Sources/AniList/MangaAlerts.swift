import Foundation
import UserNotifications

/// Avisos de capítulos nuevos de manga (igual que en el PC):
///  - lo que lee en AniList («Leyendo» o «Releyendo»): último capítulo en MangaUpdates y MangaDex, buscando con todos sus nombres;
///  - lo guardado en «Mi lista» desde fuentes de manga: capítulos de la ficha.
/// Sin duplicados: una vez por obra y capítulo. La primera vez solo apunta por dónde va.
/// Se revisa al abrir la app (como mucho cada 3 horas): iOS no deja a una app así mirar en segundo plano.
@MainActor
enum MangaAlerts {
    private static let seenKey = "mangaAlerts.seen"
    private static let lastKey = "mangaAlerts.last"
    private static var running = false

    private static func norm(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    private static func chapterNumber(_ name: String) -> Double {
        let pats = [#"(?:cap(?:[ií]tulo)?|ch(?:apter)?|#)\s*\.?\s*(\d+(?:\.\d+)?)"#, #"(\d+(?:\.\d+)?)(?!.*\d)"#]
        for p in pats {
            if let re = try? NSRegularExpression(pattern: p, options: .caseInsensitive),
               let m = re.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)),
               let r = Range(m.range(at: 1), in: name), let v = Double(name[r]) { return v }
        }
        return 0
    }

    private struct Reading { let id: Int; let progress: Int; let names: [String]; let title: String; let adult: Bool }

    private static func reading() async throws -> [Reading] {
        let me = try await AniList.shared.query("query { Viewer { id } }")
        guard let uid = (me["Viewer"] as? [String: Any])?["id"] as? Int else { return [] }
        let d = try await AniList.shared.query("""
        query($u:Int){ MediaListCollection(userId:$u, type:MANGA, status_in:[CURRENT, REPEATING]){ lists { entries { progress media { id isAdult synonyms title { romaji english native } } } } } }
        """, ["u": uid])
        let lists = ((d["MediaListCollection"] as? [String: Any])?["lists"] as? [[String: Any]]) ?? []
        return lists.flatMap { ($0["entries"] as? [[String: Any]]) ?? [] }.compactMap { e in
            guard let m = e["media"] as? [String: Any], let id = m["id"] as? Int else { return nil }
            let t = m["title"] as? [String: Any]
            let names = [t?["english"], t?["romaji"], t?["native"]].compactMap { $0 as? String } + ((m["synonyms"] as? [String]) ?? [])
            return Reading(id: id, progress: e["progress"] as? Int ?? 0, names: names,
                           title: (t?["english"] as? String) ?? (t?["romaji"] as? String) ?? "", adult: m["isAdult"] as? Bool ?? false)
        }
    }

    private static func json(_ req: URLRequest) async -> Any? {
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (200..<300).contains((resp as? HTTPURLResponse)?.statusCode ?? 0) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func fromMangaUpdates(_ names: [String]) async -> Double {
        let want = Set(names.map(norm))
        for n in names.prefix(3) {
            var req = URLRequest(url: URL(string: "https://api.mangaupdates.com/v1/series/search")!)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: ["search": n, "perpage": 5])
            let results = ((await json(req)) as? [String: Any])?["results"] as? [[String: Any]] ?? []
            guard let hit = results.first(where: { r in
                want.contains(norm(r["hit_title"] as? String ?? "")) || want.contains(norm((r["record"] as? [String: Any])?["title"] as? String ?? ""))
            }), let rec = hit["record"] as? [String: Any] else { continue }
            if let c = (rec["latest_chapter"] as? NSNumber)?.doubleValue, c > 0 { return c }
            if let id = rec["series_id"] as? NSNumber,
               let s = (await json(URLRequest(url: URL(string: "https://api.mangaupdates.com/v1/series/\(id)")!))) as? [String: Any] {
                return (s["latest_chapter"] as? NSNumber)?.doubleValue ?? 0
            }
        }
        return 0
    }

    private static let ratings = "contentRating[]=safe&contentRating[]=suggestive&contentRating[]=erotica&contentRating[]=pornographic"

    private static func fromMangaDex(_ names: [String]) async -> Double {
        let want = Set(names.map(norm))
        for n in names.prefix(2) {
            let q = n.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? n
            guard let url = URL(string: "https://api.mangadex.org/manga?limit=5&title=\(q)&\(ratings)"),
                  let list = ((await json(URLRequest(url: url))) as? [String: Any])?["data"] as? [[String: Any]] else { continue }
            let hit = list.first { m in
                let a = m["attributes"] as? [String: Any]
                let titles = Array(((a?["title"] as? [String: String]) ?? [:]).values)
                    + ((a?["altTitles"] as? [[String: String]]) ?? []).flatMap { Array($0.values) }
                return titles.contains { want.contains(norm($0)) }
            }
            guard let id = hit?["id"] as? String,
                  let feed = URL(string: "https://api.mangadex.org/manga/\(id)/feed?limit=1&order[chapter]=desc&translatedLanguage[]=es&translatedLanguage[]=es-la&translatedLanguage[]=en&\(ratings)")
            else { continue }
            let data = ((await json(URLRequest(url: feed))) as? [String: Any])?["data"] as? [[String: Any]]
            return Double(((data?.first?["attributes"] as? [String: Any])?["chapter"] as? String) ?? "") ?? 0
        }
        return 0
    }

    static func check(model: AppModel, force: Bool = false) async {
        guard AiringAlerts.enabled, !running else { return }
        let last = UserDefaults.standard.double(forKey: lastKey)
        guard force || Date().timeIntervalSince1970 - last > 3 * 3600 else { return }
        running = true
        defer { running = false }
        var seen = (UserDefaults.standard.dictionary(forKey: seenKey) as? [String: Double]) ?? [:]
        var lines: [String] = []
        var told: [String: Double] = [:]
        if AniList.shared.loggedIn, let list = try? await reading() {
            for m in list where !m.adult || model.showAdult {
                let latest = max(await fromMangaUpdates(m.names), await fromMangaDex(m.names))
                guard latest > 0 else { continue }
                let key = "al:\(m.id)"
                let before = seen[key]
                seen[key] = max(before ?? 0, latest)
                if let before, latest > before, latest > Double(m.progress) {
                    lines.append("\(m.title) · capítulo \(latest.formatted())")
                    for n in m.names { told[norm(n)] = latest }
                }
            }
        }
        let exts = Dictionary(ExtensionHub.shared.builtins.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for f in model.extFavorites {
            guard let id = f.extID, let link = f.extLink, let e = exts[id], !e.isAnime else { continue }
            if e.isNsfw && !model.showAdult { continue }
            guard let d = try? await ExtensionHub.shared.detail(e, link: link), !d.chapters.isEmpty else { continue }
            let latest = max(d.chapters.map { chapterNumber($0.name) }.max() ?? 0, Double(d.chapters.count))
            let key = "ext:\(id):\(link)"
            let before = seen[key]
            seen[key] = max(before ?? 0, latest)
            guard let before, latest > before else { continue }
            let name = f.extName ?? d.name
            if (told[norm(name)] ?? -1) >= latest { continue }   // ya avisado por AniList
            told[norm(name)] = latest
            lines.append("\(name) · \(d.chapters.first?.name ?? "capítulo \(latest.formatted())") (\(e.name))")
        }
        UserDefaults.standard.set(seen, forKey: seenKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastKey)
        guard !lines.isEmpty,
              (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])) == true else { return }
        for (i, l) in lines.prefix(5).enumerated() {
            let c = UNMutableNotificationContent()
            c.title = "Nuevo capítulo"
            c.body = l
            c.sound = .default
            try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "manga-\(Date().timeIntervalSince1970)-\(i)", content: c, trigger: nil))
        }
    }
}
