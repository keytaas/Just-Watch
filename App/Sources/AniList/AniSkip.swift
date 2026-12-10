import Foundation

/// Tiempos del opening y del ending de un episodio de anime, de la base de datos colaborativa de AniSkip (api.aniskip.com).
/// Se buscan por el id de MyAnimeList, que sale de AniList a partir del título de la serie.
enum AniSkip {
    struct Interval: Hashable {
        enum Kind { case opening, ending }
        let kind: Kind
        let start: Double
        let end: Double

        func contains(_ t: Double) -> Bool { t >= start && t < end - 1 }
    }

    @MainActor private static var cache: [String: [Interval]] = [:]

    /// Sin red, sin datos o si la serie no está en AniList, devuelve una lista vacía (el reproductor sigue igual).
    @MainActor
    static func intervals(series: String, episode: Int) async -> [Interval] {
        let key = "\(AniList.normalize(series))#\(episode)"
        if let hit = cache[key] { return hit }
        guard episode > 0, let mal = try? await AniList.shared.malID(for: series),
              var comps = URLComponents(string: "https://api.aniskip.com/v2/skip-times/\(mal)/\(episode)") else { return [] }
        comps.queryItems = [URLQueryItem(name: "types[]", value: "op"), URLQueryItem(name: "types[]", value: "ed"),
                            URLQueryItem(name: "episodeLength", value: "0")]
        guard let url = comps.url, let reply = try? await URLSession.shared.data(from: url),
              let json = try? JSONSerialization.jsonObject(with: reply.0) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { return [] }
        let list: [Interval] = results.compactMap { r in
            guard let i = r["interval"] as? [String: Any],
                  let s = (i["startTime"] as? NSNumber)?.doubleValue, let e = (i["endTime"] as? NSNumber)?.doubleValue, e > s else { return nil }
            switch r["skipType"] as? String {
            case "op": return Interval(kind: .opening, start: s, end: e)
            case "ed": return Interval(kind: .ending, start: s, end: e)
            default: return nil
            }
        }
        cache[key] = list
        return list
    }
}
