import SwiftUI
import UserNotifications

/// Calendario de estrenos de AniList y avisos de episodios nuevos de lo que sigue.
struct Airing: Identifiable, Hashable {
    var id: String { "\(mediaID)-\(episode)" }
    let mediaID: Int
    let episode: Int
    let airingAt: Date
    let title: String
    let cover: URL?
    let adult: Bool
    /// Estado en su lista de AniList ("" = no la sigue).
    let status: String

    /// Solo «Viendo» y «Volviendo a ver».
    var followed: Bool { ["CURRENT", "REPEATING"].contains(status) }

    /// Estrenos entre dos fechas, en orden.
    @MainActor
    static func between(_ from: Date, _ to: Date) async throws -> [Airing] {
        var out: [Airing] = []
        for page in 1...6 {
            let d = try await AniList.shared.query("""
            query($a:Int,$b:Int,$p:Int){ Page(page:$p, perPage:50){ pageInfo { hasNextPage } airingSchedules(airingAt_greater:$a, airingAt_lesser:$b, sort:TIME){ episode airingAt media { id title { romaji english } coverImage { large } isAdult mediaListEntry { status } } } } }
            """, ["a": Int(from.timeIntervalSince1970), "b": Int(to.timeIntervalSince1970), "p": page])
            let pg = d["Page"] as? [String: Any]
            for a in (pg?["airingSchedules"] as? [[String: Any]]) ?? [] {
                guard let m = a["media"] as? [String: Any], let id = m["id"] as? Int, let ep = a["episode"] as? Int,
                      let at = a["airingAt"] as? Int else { continue }
                let t = m["title"] as? [String: Any]
                out.append(Airing(mediaID: id, episode: ep, airingAt: Date(timeIntervalSince1970: TimeInterval(at)),
                                  title: (t?["english"] as? String) ?? (t?["romaji"] as? String) ?? "",
                                  cover: ((m["coverImage"] as? [String: Any])?["large"] as? String).flatMap(URL.init),
                                  adult: m["isAdult"] as? Bool ?? false,
                                  status: (m["mediaListEntry"] as? [String: Any])?["status"] as? String ?? ""))
            }
            if (pg?["pageInfo"] as? [String: Any])?["hasNextPage"] as? Bool != true { break }
        }
        return out
    }
}

/// Avisos: al abrir la app se programan notificaciones locales a la hora de estreno de lo que sigue (próximos 7 días),
/// así llegan aunque la app esté cerrada.
@MainActor
enum AiringAlerts {
    static var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "airing.alerts") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "airing.alerts") }
    }
    private static var lastRun = Date.distantPast

    static func refresh(showAdult: Bool, force: Bool = false) async {
        let center = UNUserNotificationCenter.current()
        guard enabled, AniList.shared.loggedIn else {
            if !enabled { await clear() }
            return
        }
        guard force || Date().timeIntervalSince(lastRun) > 3600 else { return }
        lastRun = Date()
        guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true,
              let list = try? await Airing.between(Date(), Date().addingTimeInterval(7 * 86400)) else { return }
        await clear()
        for a in list.filter({ $0.followed && (!$0.adult || showAdult) }).prefix(50) {
            let c = UNMutableNotificationContent()
            c.title = "Nuevo episodio"
            c.body = "\(a.title) · episodio \(a.episode)"
            c.sound = .default
            let secs = a.airingAt.timeIntervalSinceNow
            guard secs > 5 else { continue }
            try? await center.add(UNNotificationRequest(identifier: "airing-\(a.id)", content: c,
                                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: secs, repeats: false)))
        }
    }

    static func clear() async {
        let center = UNUserNotificationCenter.current()
        let ids = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("airing-") }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
}

/// Calendario de la semana (pestaña de la página de AniList).
struct AiringCalendarView: View {
    @Environment(AppModel.self) private var model
    @State private var al = AniList.shared
    @State private var day = 0
    @State private var mine = AniList.shared.loggedIn
    @State private var alerts = AiringAlerts.enabled
    @State private var list: [Airing]?
    @State private var error: String?

    private func start(_ i: Int) -> Date { Calendar.current.date(byAdding: .day, value: i, to: Calendar.current.startOfDay(for: Date()))! }
    private func label(_ i: Int) -> String {
        if i == 0 { return "Hoy" }
        if i == 1 { return "Mañana" }
        let f = DateFormatter(); f.locale = Locale(identifier: "es"); f.dateFormat = "EEE d"
        return f.string(from: start(i)).capitalized
    }
    private var shown: [Airing] {
        (list ?? []).filter { (!$0.adult || model.showAdult) && (!mine || $0.followed) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(0..<7, id: \.self) { i in
                        Button { withAnimation(.snappy) { day = i } } label: {
                            Text(label(i)).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(day == i ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(.white.opacity(0.08)), in: Capsule())
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal)
            }
            if al.loggedIn {
                VStack(spacing: 6) {
                    Toggle("Solo lo que sigo", isOn: $mine)
                    Toggle("Avisarme de episodios y capítulos nuevos", isOn: $alerts)
                        .onChange(of: alerts) { _, v in
                            AiringAlerts.enabled = v
                            Task { await AiringAlerts.refresh(showAdult: model.showAdult, force: true) }
                        }
                }
                .font(.subheadline)
                .padding(.horizontal)
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.orange).padding(.horizontal) }
            if list == nil {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
            } else if shown.isEmpty {
                EmptyStateView(icon: "calendar", title: mine ? "Nada de lo que sigue" : "Sin estrenos",
                               message: mine ? "Ningún anime de su lista se estrena este día." : "No hay estrenos este día.")
                    .padding(.top, 20)
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(shown) { a in
                        Button { model.search(a.title) } label: {
                            HStack(spacing: 12) {
                                RemoteImage(url: a.cover).frame(width: 46, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(a.title).font(.subheadline.weight(.semibold)).lineLimit(2).foregroundStyle(.primary)
                                    Text("Episodio \(a.episode) · \(a.airingAt.formatted(date: .omitted, time: .shortened))\(a.airingAt < Date() ? " · ya salió" : "")")
                                        .font(.caption).foregroundStyle(.secondary)
                                    if a.followed { Text("● en su lista").font(.caption2.weight(.semibold)).foregroundStyle(Color(red: 0.48, green: 0.64, blue: 1)) }
                                }
                                Spacer()
                            }
                            .padding(10)
                            .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal)
            }
        }
        .task(id: day) {
            list = nil
            error = nil
            do { list = try await Airing.between(start(day).addingTimeInterval(-1), start(day + 1)) }
            catch { self.error = error.localizedDescription; list = [] }
        }
    }
}
