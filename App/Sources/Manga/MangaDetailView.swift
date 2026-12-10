import SwiftUI

struct ReaderLaunch: Identifiable {
    var id: String { "\(index)-\(startPage)" }
    var index: Int
    var startPage: Int
}

struct MangaDetailView: View {
    let manga: MangaSummary
    @Environment(AppModel.self) private var model
    @State private var info: MangaSummary?
    @State private var chapters: [MangaChapter] = []
    @State private var loading = true
    @State private var error: String?
    @State private var newestFirst = true
    @State private var expanded = false
    @State private var reading: ReaderLaunch?
    @State private var appear = false
    @State private var notice: String?

    private var current: MangaSummary { info ?? manga }
    private var shownChapters: [MangaChapter] { newestFirst ? chapters.reversed() : chapters }

    /// Capítulo de MangaDex como .cbz en JustWatch/Manga/MangaDex[ Hentai]/<Título>/.
    private func downloadChapter(_ ch: MangaChapter, to dest: DownloadDest = .server) {
        if let why = startChapter(ch, to: dest) { notice = why }
        else { notice = "Descargando «\(ch.label)» \(dest.sentNotice) (Ajustes › Descargas)." }
    }

    /// Pone el capítulo en la cola; devuelve el motivo si falla.
    private func startChapter(_ ch: MangaChapter, to dest: DownloadDest) -> String? {
        let provider = model.manga
        let saver = false   // las descargas, siempre en calidad completa
        let meta = DownloadManager.SeriesMeta(name: current.title, imageUrl: current.coverURL,
                                              description: current.description ?? "", genres: current.tags)
        do {
            try DownloadManager.shared.downloadMangaChapter(source: "MangaDex", adult: current.isAdult, title: current.title,
                                                            chapter: ch.label, meta: meta, dest: dest) {
                try await provider.pages(for: ch, dataSaver: saver).map { ($0, [:]) }
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Varios capítulos, del más viejo al más nuevo.
    private func downloadBatch(_ dest: DownloadDest, _ b: DownloadBatch) {
        let start = model.readingProgress(for: current).flatMap { p in chapters.firstIndex { $0.id == p.chapterID } } ?? -1
        let list: [MangaChapter]
        switch b {
        case .next(let n): list = Array(chapters.dropFirst(start + 1).prefix(n))
        case .unseen: list = chapters.filter { !model.readChapters.contains($0.id) }
        case .all: list = chapters
        }
        guard !list.isEmpty else { notice = "No hay capítulos que descargar."; return }
        var lastError: String?
        var failed = 0
        for ch in list { if let why = startChapter(ch, to: dest) { failed += 1; lastError = why } }
        notice = failed == 0 ? "Mandados \(list.count) capítulos \(dest.sentNotice) (Ajustes › Descargas)."
                             : "Mandados \(list.count - failed) de \(list.count). \(lastError ?? "")"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StretchyHeader(url: current.coverURL, height: 360)
                    .blur(radius: 18)
                    .opacity(0.8)
                content
                    .padding(.top, -200)
                    .opacity(appear ? 1 : 0)
                    .offset(y: appear ? 0 : 30)
            }
            .padding(.bottom, 40)
        }
        .ignoresSafeArea(edges: .top)
        .alert("Descargas", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(notice ?? "") }
        .scrollIndicators(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                let fav = model.isMangaFavorite(current)
                Button { withAnimation(.snappySpring) { model.toggleMangaFavorite(current) } } label: {
                    Image(systemName: fav ? "heart.fill" : "heart")
                        .foregroundStyle(fav ? Theme.accent : .white)
                        .contentTransition(.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: fav)
                        .padding(8)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .sensoryFeedback(.impact(weight: .light), trigger: fav)
            }
            ToolbarItem(placement: .topBarTrailing) { AddToPlaylistButton(entry: .manga(current)) }
            ToolbarItem(placement: .topBarTrailing) { AniListFavButton(title: current.title, type: .manga) }
        }
        .task {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { appear = true }
            await load()
        }
        .fullScreenCover(item: $reading) { launch in
            MangaReaderView(manga: current, chapters: chapters, startIndex: launch.index, startPage: launch.startPage)
        }
    }

    private func load() async {
        loading = true
        error = nil
        async let d = try? model.manga.detail(manga)
        do {
            let ch = try await model.manga.chapters(for: manga, languages: model.mangaLanguage.codes)
            withAnimation(.smooth) { chapters = ch }
        } catch {
            self.error = error.localizedDescription
        }
        if let full = await d { withAnimation(.smooth) { info = full } }
        loading = false
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom, spacing: 16) {
                Color.clear
                    .frame(width: 130, height: 195)
                    .overlay(RemoteImage(url: current.coverURL, placeholderIcon: "book"))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.5), radius: 16, y: 10)
                VStack(alignment: .leading, spacing: 6) {
                    Label("Manga", systemImage: "book.fill")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(AppSection.manga.gradient, in: Capsule())
                    Text(current.title)
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .lineLimit(3)
                    if let a = current.author { Text(a).font(.subheadline).foregroundStyle(.secondary) }
                    HStack(spacing: 8) {
                        if let s = current.statusLabel { Text(s) }
                        if let y = current.year { Text(String(y)) }
                        if !chapters.isEmpty { Text("\(chapters.count) caps.") }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                }
            }
            .padding(.horizontal)

            HStack(spacing: 10) {
                readButton
                if !chapters.isEmpty {
                    DownloadBatchMenu(unit: "capítulo", units: "capítulos", action: downloadBatch) {
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.title2)
                            .frame(width: 54, height: 54)
                            .background(Theme.surfaceStrong, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .foregroundStyle(.white)
                    }
                    .accessibilityLabel("Descargar")
                }
            }
            .padding(.horizontal)

            if !current.tags.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(current.tags, id: \.self) { t in
                            Text(t).font(.caption.weight(.semibold))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Theme.surfaceStrong, in: Capsule())
                        }
                    }
                    .padding(.horizontal)
                }
                .scrollIndicators(.hidden)
            }

            if let d = current.description {
                VStack(alignment: .leading, spacing: 6) {
                    Text(d).font(.subheadline).foregroundStyle(.white.opacity(0.85)).lineLimit(expanded ? nil : 4)
                    if d.count > 220 {
                        Button(expanded ? "Ver menos" : "Ver más") { withAnimation(.smooth) { expanded.toggle() } }
                            .font(.subheadline.weight(.semibold))
                    }
                }
                .padding(.horizontal)
            }

            chapterSection
        }
    }

    @ViewBuilder
    private var readButton: some View {
        if !chapters.isEmpty {
            let progress = model.readingProgress(for: current)
            let resumeIndex = progress.flatMap { p in chapters.firstIndex { $0.id == p.chapterID } }
            Button {
                if let i = resumeIndex { reading = ReaderLaunch(index: i, startPage: progress?.page ?? 0) }
                else { reading = ReaderLaunch(index: 0, startPage: 0) }
            } label: {
                HStack {
                    Image(systemName: "book.fill")
                    if let i = resumeIndex { Text("Continuar · \(chapters[i].label)") }
                    else { Text("Empezar a leer · \(chapters[0].label)") }
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(AppSection.manga.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .foregroundStyle(.white)
                .shadow(color: AppSection.manga.colors[0].opacity(0.4), radius: 12, y: 6)
            }
            .buttonStyle(PressableStyle())
        }
    }

    private var chapterSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Capítulos").font(.title3.bold())
                Spacer()
                Button {
                    withAnimation(.snappySpring) { newestFirst.toggle() }
                } label: {
                    Label(newestFirst ? "Más nuevos" : "Más antiguos", systemImage: "arrow.up.arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Theme.surfaceStrong, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)

            if loading && chapters.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding()
            } else if let error, chapters.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).padding(.horizontal)
            } else if chapters.isEmpty {
                EmptyStateView(icon: "text.book.closed", title: "Sin capítulos",
                               message: "No hay capítulos en \(model.mangaLanguage.title.lowercased()). Prueba otro idioma en Ajustes.",
                               colors: AppSection.manga.colors)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(Array(shownChapters.enumerated()), id: \.element.id) { i, ch in
                        Button {
                            if let idx = chapters.firstIndex(of: ch) { reading = ReaderLaunch(index: idx, startPage: 0) }
                        } label: {
                            ChapterRow(chapter: ch, read: model.readChapters.contains(ch.id),
                                       current: model.readingProgress(for: current)?.chapterID == ch.id)
                        }
                        .buttonStyle(PressableStyle(scale: 0.97))
                        .contextMenu {
                            ForEach(DownloadDest.allCases) { d in
                                Button { downloadChapter(ch, to: d) } label: { Label("Descargar \(d.label.lowercased())", systemImage: d.icon) }
                            }
                        }
                        .staggered(i % 20)
                    }
                }
                .padding(.horizontal)
            }
        }
    }
}

struct ChapterRow: View {
    let chapter: MangaChapter
    let read: Bool
    let current: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text(chapter.flag).font(.title3)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if let v = chapter.volume { Text("Vol. \(v)").foregroundStyle(.secondary) }
                    Text(chapter.label).fontWeight(.semibold)
                }
                .font(.subheadline)
                if let t = chapter.title, chapter.number != nil {
                    Text(t).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if let g = chapter.group { Text(g).lineLimit(1) }
                    if let d = chapter.publishedAt { Text(d.formatted(.relative(presentation: .named))) }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            Spacer()
            if current {
                Image(systemName: "bookmark.fill").foregroundStyle(AppSection.manga.gradient)
            } else if read {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green.opacity(0.8))
            }
        }
        .foregroundStyle(.white)
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .opacity(read && !current ? 0.55 : 1)
    }
}
