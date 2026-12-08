import SwiftUI

// MARK: - Tarjetas y filas

struct MangaCard: View {
    let manga: MangaSummary
    var width: CGFloat? = 120
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(RemoteImage(url: manga.coverURL, placeholderIcon: "book"))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.08)))
                .overlay(alignment: .topTrailing) {
                    if manga.isAdult {
                        Text("+18").font(.system(size: 10, weight: .heavy, design: .rounded))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(AppSection.hentai.gradient, in: Capsule())
                            .padding(6)
                    }
                }
                .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
            Text(manga.title)
                .font(.footnote.weight(.semibold))
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let subtitle {
                Text(subtitle).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .frame(width: width)
    }
}

struct MangaGrid: View {
    let items: [MangaSummary]
    var onReachEnd: (() -> Void)? = nil
    private let columns = [GridItem(.adaptive(minimum: 105, maximum: 160), spacing: 14)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 18) {
            ForEach(Array(items.enumerated()), id: \.element.id) { i, m in
                NavigationLink(value: m) { MangaCard(manga: m, width: nil) }
                    .buttonStyle(PressableStyle())
                    .staggered(i % 24)
                    .onAppear { if i == items.count - 1 { onReachEnd?() } }
            }
        }
        .padding(.horizontal)
    }
}

struct MangaListRow: View {
    let list: MangaList
    var title: String? = nil
    @Environment(AppModel.self) private var model
    @State private var items: [MangaSummary] = []
    @State private var loaded = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NavigationLink(value: list) {
                HStack(spacing: 8) {
                    Image(systemName: list.icon).foregroundStyle(AppSection.manga.gradient)
                    Text(title ?? list.title).font(.title3.bold())
                    Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal)

            if failed {
                Label("No se pudo cargar MangaDex.", systemImage: "wifi.exclamationmark")
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        if !loaded {
                            ForEach(0..<6, id: \.self) { _ in PosterSkeleton(width: 120) }
                        } else {
                            ForEach(items) { m in
                                NavigationLink(value: m) { MangaCard(manga: m) }
                                    .buttonStyle(PressableStyle())
                                    .scrollTransition(.interactive, axis: .horizontal) { c, phase in
                                        c.scaleEffect(phase.isIdentity ? 1 : 0.9).opacity(phase.isIdentity ? 1 : 0.6)
                                    }
                            }
                        }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
                .scrollTargetBehavior(.viewAligned)
            }
        }
        .task(id: model.mangaLanguage) {
            do {
                let r = try await model.manga.list(list, offset: 0, languages: model.mangaLanguage.codes,
                                                   includeAdult: model.adultAccessible)
                withAnimation(.smooth) { items = r; loaded = true; failed = false }
            } catch {
                withAnimation(.smooth) { failed = true }
            }
        }
    }
}

// MARK: - Inicio de Manga (dentro del apartado)

struct MangaHomeView: View {
    var showsSearch = true
    var includeAdult = true
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [MangaSummary] = []
    @State private var searching = false

    private var lists: [MangaList] {
        var l: [MangaList] = [.popular, .latest, .topRated, .newest]
        if includeAdult && model.adultAccessible { l.append(.adult) }
        return l
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 26) {
            if showsSearch { HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Buscar manga…", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { withAnimation { query = "" } } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                }
            }
            .padding(12)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(.horizontal) }

            if query.trimmingCharacters(in: .whitespaces).count >= 2 {
                if searching && results.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
                } else if results.isEmpty {
                    EmptyStateView(icon: "book.closed", title: "Sin resultados", message: "No encontré “\(query)” en tu idioma.", colors: AppSection.manga.colors)
                } else {
                    MangaGrid(items: results.filter { !model.isMangaHidden($0) })
                        .transition(.opacity)
                }
            } else {
                if !model.continueReading.isEmpty { continueRow }
                let following = model.mangaFavorites.filter { !model.isMangaHidden($0) }
                if !following.isEmpty { staticRow("Siguiendo", icon: "heart.fill", items: following) }
                ForEach(lists) { MangaListRow(list: $0) }
                Text("Fuente: MangaDex · \(model.mangaLanguage.title)")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            }
        }
        .animation(.smooth, value: query.isEmpty)
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { results = []; return }
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            searching = true
            let r = (try? await model.manga.search(q, languages: model.mangaLanguage.codes, includeAdult: model.adultAccessible)) ?? []
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) { results = r }
            searching = false
        }
    }

    private var continueRow: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Continuar leyendo").font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(model.continueReading) { p in
                        NavigationLink(value: p.manga) {
                            MangaCard(manga: p.manga, subtitle: "\(p.chapterLabel) · pág. \(p.page + 1)")
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func staticRow(_ title: String, icon: String, items: [MangaSummary]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(items) { m in
                        NavigationLink(value: m) { MangaCard(manga: m) }.buttonStyle(PressableStyle())
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
        }
    }
}

// MARK: - Lista completa con scroll infinito

struct MangaListScreen: View {
    let list: MangaList
    @Environment(AppModel.self) private var model
    @State private var items: [MangaSummary] = []
    @State private var loading = false
    @State private var end = false

    var body: some View {
        ScrollView {
            MangaGrid(items: items) { Task { await loadMore() } }
                .padding(.vertical)
            if loading { ProgressView().padding() }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(list.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { if items.isEmpty { await loadMore() } }
    }

    private func loadMore() async {
        guard !loading, !end else { return }
        loading = true
        let r = (try? await model.manga.list(list, offset: items.count, languages: model.mangaLanguage.codes,
                                             includeAdult: model.adultAccessible)) ?? []
        let known = Set(items.map(\.id))
        withAnimation(.smooth) { items += r.filter { !known.contains($0.id) } }
        end = r.isEmpty
        loading = false
    }
}
