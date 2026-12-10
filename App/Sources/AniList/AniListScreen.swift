import SwiftUI

/// Página de AniList (como en el PC): perfil, estadísticas y la lista por estado con +1 / −1.
struct AniListScreen: View {
    @Environment(AppModel.self) private var model
    @State private var al = AniList.shared
    @State private var me: AniList.Profile?
    @State private var status = "CURRENT"
    @State private var list: [AniList.Entry]?
    @State private var error: String?

    private let statuses = [("CURRENT", "Viendo"), ("PLANNING", "Pendiente"), ("COMPLETED", "Completado"), ("PAUSED", "En pausa"), ("CAL", "Calendario")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !al.loggedIn {
                    EmptyStateView(icon: "person.crop.circle.badge.questionmark", title: "Conecte AniList",
                                   message: "Inicie sesión en Ajustes › AniList y +18, o en el PC: la sesión llega sola por Jellyfin.")
                        .padding(.top, 60)
                } else {
                    header
                    Picker("Estado", selection: $status) {
                        ForEach(statuses, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal)
                    if let error { Text(error).font(.footnote).foregroundStyle(.orange).padding(.horizontal) }
                    if status == "CAL" {
                        AiringCalendarView()
                    } else if let list {
                        if list.isEmpty {
                            EmptyStateView(icon: "tray", title: "Lista vacía", message: "No hay nada en este estado.").padding(.top, 30)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110, maximum: 170), spacing: 14)], spacing: 18) {
                                ForEach(list) { e in entryCard(e) }
                            }
                            .padding(.horizontal)
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("AniList")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: al.loggedIn) {
            guard al.loggedIn, me == nil else { return }
            do { me = try await al.profile() } catch { self.error = error.localizedDescription }
        }
        .task(id: "\(status):\(me?.id ?? 0)") {
            guard let me, status != "CAL" else { return }
            list = nil
            do { list = try await al.myList(user: me.id, status: status) } catch { self.error = error.localizedDescription; list = [] }
        }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear.frame(height: 170)
                .overlay { if let b = me?.banner { RemoteImage(url: b) } else { Theme.gradient } }
                .clipped()
                .overlay(LinearGradient(colors: [.clear, Theme.background.opacity(0.9)], startPoint: .top, endPoint: .bottom))
            HStack(spacing: 14) {
                RemoteImage(url: me?.avatar).frame(width: 70, height: 70).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(me?.name ?? "…").font(.title2.bold())
                    if let me {
                        Text("\(me.count) animes · \(me.episodes) episodios · \(me.minutes / 60 / 24) días")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding()
        }
    }

    private func entryCard(_ e: AniList.Entry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { model.search(e.english ?? e.romaji) } label: {
                Color.clear.aspectRatio(2 / 3, contentMode: .fit)
                    .overlay(RemoteImage(url: e.cover))
                    .overlay(alignment: .bottom) {
                        if let t = e.total, t > 0 {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(.white.opacity(0.25))
                                    Rectangle().fill(Theme.gradient).frame(width: g.size.width * min(1, Double(e.progress) / Double(t)))
                                }
                            }
                            .frame(height: 4)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(PressableStyle())
            .contextMenu { Button { UIPasteboard.general.string = e.name } label: { Label("Copiar nombre", systemImage: "doc.on.doc") } }
            Text(e.name).font(.caption.weight(.semibold)).lineLimit(2)
            if e.english != nil, e.english != e.romaji { Text(e.romaji).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            Text(sub(e)).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
            HStack(spacing: 8) {
                stepper("minus", e, -1)
                stepper("plus", e, 1)
            }
        }
    }

    private func sub(_ e: AniList.Entry) -> String {
        var s = "\(e.progress)\(e.total.map { " / \($0)" } ?? "") episodios"
        if let n = e.nextEpisode, let d = e.nextInDays { s += " · ep \(n) en \(d) d" }
        return s
    }

    private func stepper(_ icon: String, _ e: AniList.Entry, _ delta: Int) -> some View {
        Button {
            let p = max(0, e.progress + delta)
            if let i = list?.firstIndex(where: { $0.id == e.id }) { list?[i].progress = p }
            Task {
                do { try await al.setProgress(mediaID: e.mediaID, progress: p, total: e.total) } catch { self.error = error.localizedDescription }
            }
        } label: {
            Image(systemName: icon).font(.caption.bold()).frame(width: 30, height: 30).background(.white.opacity(0.1), in: Circle())
        }
        .buttonStyle(PressableStyle())
    }
}
