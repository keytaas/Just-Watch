import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 30) {
                    AniHero()
                    SectionChipsRow()
                    if !model.continueWatching.isEmpty { ContinueWatchingRow() }
                    MyListRow()
                    AniRow(title: "Estrenos de la temporada", kind: .trending)
                    AniRow(title: "Populares", kind: .popular, accent: [.orange, .pink])
                    if model.isLoading && model.allCategories.isEmpty {
                        ForEach(0..<2, id: \.self) { _ in SkeletonRow() }
                    } else if model.hasLoaded && model.allCategories.isEmpty && !model.errors.isEmpty {
                        Label(model.errors.first ?? "", systemImage: "antenna.radiowaves.left.and.right.slash")
                            .font(.footnote).foregroundStyle(.secondary).padding(.horizontal)
                    }
                    ForEach(model.homeRows) { row in
                        CategoryRow(category: row.category, section: row.section)
                    }
                    HomeGroupTitle(title: "Manga", icon: "book.fill")
                    AniRow(title: "Manga en tendencia", kind: .manga, accent: [.teal, .blue])
                    MangaListRow(list: .popular, title: "Manga popular en MangaDex")
                    if model.adultAccessible {
                        HomeGroupTitle(title: "Hentai", icon: "flame.fill")
                        AniRow(title: "Hentai en tendencia", kind: .trending, adult: true, accent: [.pink, .purple])
                        HomeGroupTitle(title: "Hentai manga", icon: "book.closed.fill")
                        AniRow(title: "Hentai manga en tendencia", kind: .manga, adult: true, accent: [.pink, .red])
                    }
                    if !model.errors.isEmpty && !model.allCategories.isEmpty {
                        Label("Algunas categorías no cargaron. Desliza hacia abajo para reintentar.", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                    }
                }
                .padding(.bottom, 40)
            }
            .ignoresSafeArea(edges: .top)
            .scrollIndicators(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .refreshable { await model.refresh(force: true) }
            .toolbar(.hidden, for: .navigationBar)
            .appDestinations()
        }
    }
}

struct SectionChipsRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(Array(model.visibleSections.enumerated()), id: \.element) { i, section in
                    NavigationLink(value: section) {
                        HStack(spacing: 8) {
                            Image(systemName: section.icon)
                            Text(section.title)
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(section.gradient, in: Capsule())
                        .shadow(color: section.colors[0].opacity(0.4), radius: 8, y: 4)
                    }
                    .buttonStyle(PressableStyle())
                    .staggered(i)
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }
}

struct CategoryRow: View {
    let category: MediaCategory
    let section: AppSection

    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []
    @State private var loaded = false

    var body: some View {
        Group {
            if loaded && items.isEmpty {
                EmptyView()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    NavigationLink(value: category) {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2).fill(section.gradient).frame(width: 4, height: 20)
                            Text(category.name).font(.title3.bold()).lineLimit(1)
                            Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)

                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            if !loaded {
                                ForEach(0..<6, id: \.self) { _ in PosterSkeleton() }
                            } else {
                                ForEach(items.prefix(30)) { item in
                                    NavigationLink(value: item) { PosterCard(item: item) }
                                        .buttonStyle(PressableStyle())
                                        .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                            content
                                                .scaleEffect(phase.isIdentity ? 1 : 0.9)
                                                .opacity(phase.isIdentity ? 1 : 0.6)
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
        }
        .task {
            guard !loaded else { return }
            let result = (try? await model.items(in: category)) ?? []
            withAnimation(.smooth) {
                items = result
                loaded = true
            }
        }
    }
}

struct SkeletonRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ShimmerView().frame(width: 160, height: 18).clipShape(Capsule()).padding(.horizontal)
            HStack(spacing: 14) { ForEach(0..<4, id: \.self) { _ in PosterSkeleton() } }
                .padding(.horizontal)
        }
    }
}

struct ContinueWatchingRow: View {
    @Environment(AppModel.self) private var model
    @State private var playing: PlaybackRequest?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Continuar viendo").font(.title3.bold()).padding(.horizontal)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(model.continueWatching) { entry in
                        Button { playing = entry.request } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color.clear
                                    .frame(width: 230, height: 130)
                                    .overlay(RemoteImage(url: entry.item.backdropURL ?? entry.item.posterURL))
                                    .overlay {
                                        Image(systemName: "play.circle.fill")
                                            .font(.system(size: 40))
                                            .foregroundStyle(.white.opacity(0.9))
                                            .shadow(radius: 6)
                                    }
                                    .overlay(alignment: .bottom) {
                                        GeometryReader { geo in
                                            ZStack(alignment: .leading) {
                                                Rectangle().fill(.white.opacity(0.25))
                                                Rectangle().fill(Theme.gradient).frame(width: geo.size.width * entry.fraction)
                                            }
                                        }
                                        .frame(height: 4)
                                    }
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                Text(entry.title).font(.footnote.weight(.semibold)).lineLimit(1)
                                if let sub = entry.subtitle {
                                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                            .frame(width: 230)
                        }
                        .buttonStyle(PressableStyle())
                        .contextMenu {
                            Button(role: .destructive) {
                                withAnimation { model.removeProgress(entry) }
                            } label: { Label("Quitar", systemImage: "xmark") }
                        }
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
        }
        .fullScreenCover(item: $playing) { PlayerScreen(request: $0) }
    }
}
