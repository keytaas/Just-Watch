import SwiftUI

// MARK: - Carrusel de AniList

/// Carrusel de Inicio con estrenos y populares de AniList (banner grande, flechas, deslizar).
/// «Ver ahora» abre el buscador global con el título en inglés, para ver todas las fuentes que lo tienen.
struct AniHero: View {
    @Environment(AppModel.self) private var model
    @State private var list: [AniList.Showcase] = []
    @State private var index = 0
    @State private var paused = false
    private let timer = Timer.publish(every: 7, on: .main, in: .common).autoconnect()
    private let height: CGFloat = 500

    var body: some View {
        ZStack(alignment: .bottom) {
            if list.isEmpty {
                ZStack {
                    AnimatedBackground()
                    VStack(spacing: 10) {
                        AppLogo(size: 70)
                        Text("Just-Play").font(.system(size: 30, weight: .heavy, design: .rounded))
                        ProgressView().tint(.white).padding(.top, 6)
                    }
                }
            } else {
                TabView(selection: $index) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                        AniHeroPage(media: m) { model.search(m.searchName) }.tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { _ in paused = true }.onEnded { _ in paused = false })

                HStack(spacing: 5) {
                    ForEach(list.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == index ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(.white.opacity(0.35)))
                            .frame(width: i == index ? 18 : 6, height: 6)
                    }
                }
                .padding(.bottom, 12)
                .animation(.snappySpring, value: index)
            }
        }
        .frame(height: height)
        .overlay {
            if list.count > 1 {
                HStack {
                    arrow("chevron.left") { index = (index - 1 + list.count) % list.count }
                    Spacer()
                    arrow("chevron.right") { index = (index + 1) % list.count }
                }
                .padding(.horizontal, 8)
                .offset(y: -40)
            }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 8) {
                AppLogo(size: 30)
                Text("Just-Play").font(.system(size: 20, weight: .heavy, design: .rounded))
            }
            .padding(.horizontal)
            .padding(.top, 60)
            .shadow(color: .black.opacity(0.5), radius: 6)
        }
        .onReceive(timer) { _ in
            guard list.count > 1, !paused else { return }
            withAnimation(.smooth(duration: 0.8)) { index = (index + 1) % list.count }
        }
        .task {
            guard list.isEmpty else { return }
            async let a = AniList.shared.showcase(.trending)
            async let b = AniList.shared.showcase(.popular)
            let (t, p) = await (a, b)
            var seen = Set<Int>()
            // Primero estrenos, luego populares; solo los que tienen banner (si no, se ve borroso).
            let mixed = (t.prefix(6) + p.prefix(6)).filter { $0.banner != nil && seen.insert($0.id).inserted }
            withAnimation(.smooth) { list = Array(mixed.isEmpty ? (t + p).prefix(10) : mixed.prefix(10)) }
        }
    }

    private func arrow(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.smooth(duration: 0.6)) { action() }
        } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .frame(width: 34, height: 34)
                .background(.ultraThinMaterial, in: Circle())
                .foregroundStyle(.white)
        }
        .buttonStyle(PressableStyle())
    }
}

private struct AniHeroPage: View {
    let media: AniList.Showcase
    var onWatch: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .overlay(RemoteImage(url: media.banner ?? media.cover))
                .clipped()
            LinearGradient(stops: [
                .init(color: .black.opacity(0.45), location: 0),
                .init(color: .clear, location: 0.25),
                .init(color: Theme.background.opacity(0.65), location: 0.55),
                .init(color: Theme.background, location: 1),
            ], startPoint: .top, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 10) {
                Text(media.mainName)
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
                    .lineLimit(2).minimumScaleFactor(0.75)
                    .shadow(radius: 8)
                    .contextMenu { Button { UIPasteboard.general.string = media.mainName } label: { Label("Copiar nombre", systemImage: "doc.on.doc") } }
                if media.mainName.lowercased() != media.romaji.lowercased() {
                    Text(media.romaji).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                HStack(spacing: 10) {
                    if let s = media.score { Label("\(s)%", systemImage: "star.fill") }
                    if let f = media.format { Text(f.replacingOccurrences(of: "_", with: " ")) }
                    if !media.genres.isEmpty { Text(media.genres.prefix(3).joined(separator: " · ")).lineLimit(1) }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.8))
                if !media.synopsis.isEmpty {
                    Text(media.synopsis).font(.footnote).foregroundStyle(.white.opacity(0.75)).lineLimit(2)
                }
                Button(action: onWatch) {
                    Label("Ver ahora", systemImage: "play.fill")
                        .font(.headline)
                        .padding(.horizontal, 22).padding(.vertical, 12)
                        .background(.white, in: Capsule())
                        .foregroundStyle(.black)
                }
                .buttonStyle(PressableStyle())
                .padding(.top, 4)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 36)
        }
    }
}

// MARK: - Filas de AniList

/// Fila de portadas de AniList; al tocar una se busca en todas las fuentes.
struct AniRow: View {
    let title: String
    let kind: AniList.ShowcaseKind
    var adult = false
    var accent: [Color] = [Theme.accent, Theme.accent.opacity(0.6)]

    @Environment(AppModel.self) private var model
    @State private var list: [AniList.Showcase] = []
    @State private var loaded = false

    var body: some View {
        Group {
            if loaded && list.isEmpty {
                EmptyView()
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 2).fill(LinearGradient(colors: accent, startPoint: .top, endPoint: .bottom)).frame(width: 4, height: 20)
                        Text(title).font(.title3.bold()).lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) {
                            if !loaded {
                                ForEach(0..<6, id: \.self) { _ in PosterSkeleton() }
                            } else {
                                ForEach(list) { m in
                                    Button { model.search(m.searchName) } label: { AniCard(media: m) }
                                        .buttonStyle(PressableStyle())
                                        .contextMenu {
                                            Button { UIPasteboard.general.string = m.mainName } label: { Label("Copiar nombre", systemImage: "doc.on.doc") }
                                            Button { model.search(m.searchName) } label: { Label("Buscar en las fuentes", systemImage: "magnifyingglass") }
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
            let r = await AniList.shared.showcase(kind, adult: adult)
            withAnimation(.smooth) { list = r; loaded = true }
        }
    }
}

private struct AniCard: View {
    let media: AniList.Showcase

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(RemoteImage(url: media.cover))
                .overlay(alignment: .topTrailing) {
                    if let s = media.score {
                        Text("\(s)%").font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.black.opacity(0.6), in: Capsule())
                            .padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 5)
            Text(media.mainName)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 130)
    }
}

// MARK: - Mi lista

/// «Me gusta» en Inicio: favoritos de servidores y de fuentes integradas juntos.
struct MyListRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let entries = model.likedEntries
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Mi lista").font(.title3.bold()).padding(.horizontal)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(entries.prefix(30)) { e in
                            SavedEntryLink(entry: e) { SavedCard(entry: e, width: 120, tag: model.sourceTag(of: e)) }
                                .buttonStyle(PressableStyle())
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}

/// Título de grupo («Manga», «Hentai»…).
struct HomeGroupTitle: View {
    let title: String
    let icon: String

    var body: some View {
        Label(title, systemImage: icon)
            .font(.system(size: 24, weight: .heavy, design: .rounded))
            .padding(.horizontal)
            .padding(.top, 6)
    }
}
