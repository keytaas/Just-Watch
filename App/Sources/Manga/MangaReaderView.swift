import SwiftUI

enum ReaderMode: String, CaseIterable, Identifiable {
    case vertical, paged, pagedRTL
    var id: String { rawValue }
    var title: String {
        switch self {
        case .vertical: "Vertical (webtoon)"
        case .paged: "Páginas →"
        case .pagedRTL: "Páginas ← (japonés)"
        }
    }
    var icon: String {
        switch self {
        case .vertical: "arrow.down.doc"
        case .paged: "book"
        case .pagedRTL: "book.closed"
        }
    }
}

struct MangaReaderView: View {
    let manga: MangaSummary
    let chapters: [MangaChapter]
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @AppStorage("reader.mode") private var modeRaw = ReaderMode.vertical.rawValue

    @State private var index: Int
    @State private var startPage: Int
    @State private var pages: [URL] = []
    @State private var loading = true
    @State private var error: String?
    @State private var page = 0
    @State private var showUI = true

    init(manga: MangaSummary, chapters: [MangaChapter], startIndex: Int, startPage: Int) {
        self.manga = manga
        self.chapters = chapters
        _index = State(initialValue: max(0, min(startIndex, chapters.count - 1)))
        _startPage = State(initialValue: startPage)
    }

    private var mode: ReaderMode { ReaderMode(rawValue: modeRaw) ?? .vertical }
    private var chapter: MangaChapter? { chapters.indices.contains(index) ? chapters[index] : nil }
    private var hasNext: Bool { index + 1 < chapters.count }
    private var hasPrev: Bool { index > 0 }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if loading {
                VStack(spacing: 12) {
                    ProgressView().tint(.white).scaleEffect(1.4)
                    Text(chapter?.label ?? "").font(.subheadline).foregroundStyle(.secondary)
                }
            } else if let error {
                VStack(spacing: 14) {
                    Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(.orange)
                    Text(error).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Button("Reintentar") { Task { await load() } }.buttonStyle(.borderedProminent)
                }
                .padding()
            } else if mode == .vertical {
                verticalReader.transition(.opacity)
            } else {
                pagedReader.transition(.opacity)
            }
        }
        .overlay(alignment: .top) { if showUI { topBar.transition(.move(edge: .top).combined(with: .opacity)) } }
        .overlay(alignment: .bottom) { if showUI && !loading { bottomBar.transition(.move(edge: .bottom).combined(with: .opacity)) } }
        .statusBarHidden(!showUI)
        .animation(.smooth(duration: 0.25), value: showUI)
        .animation(.smooth, value: mode)
        .task(id: index) { await load() }
        .onChange(of: page) { _, p in save(p) }
    }

    private func load() async {
        guard let chapter else { return }
        loading = true
        error = nil
        do {
            let urls = try await model.manga.pages(for: chapter, dataSaver: model.mangaDataSaver || DataSaver.shared.isOn)
            pages = urls
            page = min(startPage, max(0, urls.count - 1))
            startPage = 0
            loading = false
            save(page)
        } catch {
            self.error = "No se pudo abrir el capítulo.\n\(error.localizedDescription)"
            loading = false
        }
    }

    private func save(_ p: Int) {
        guard let chapter, !pages.isEmpty else { return }
        model.saveMangaProgress(manga, chapter: chapter, page: p, pageCount: pages.count)
    }

    private func go(_ delta: Int) {
        let n = index + delta
        guard chapters.indices.contains(n) else { return }
        pages = []
        page = 0
        withAnimation(.smooth) { index = n }
    }

    // MARK: Lectores

    private var verticalReader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(pages.indices, id: \.self) { i in
                        MangaPageImage(url: pages[i])
                            .id(i)
                            .onAppear { page = i }
                    }
                    chapterEnd.padding(.vertical, 40)
                }
            }
            .scrollIndicators(.hidden)
            .ignoresSafeArea()
            .onTapGesture { showUI.toggle() }
            .onAppear {
                let target = page
                if target > 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo(target, anchor: .top) }
                }
            }
        }
    }

    private var pagedReader: some View {
        TabView(selection: $page) {
            ForEach(pages.indices, id: \.self) { i in
                ZoomablePage(url: pages[i]).tag(i)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .environment(\.layoutDirection, mode == .pagedRTL ? .rightToLeft : .leftToRight)
        .ignoresSafeArea()
        .onTapGesture { showUI.toggle() }
    }

    private var chapterEnd: some View {
        VStack(spacing: 14) {
            Text("Fin de \(chapter?.label ?? "capítulo")").font(.headline).foregroundStyle(.secondary)
            if hasNext {
                Button { go(1) } label: {
                    Label("Siguiente: \(chapters[index + 1].label)", systemImage: "arrow.right.circle.fill")
                        .font(.headline)
                        .padding(.horizontal, 22).padding(.vertical, 13)
                        .background(AppSection.manga.gradient, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(PressableStyle())
            } else {
                Text("Estás al día 🎉").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Barras

    private var topBar: some View {
        HStack(spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.headline).padding(10).background(.ultraThinMaterial, in: Circle())
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(manga.title).font(.subheadline.weight(.bold)).lineLimit(1)
                Text([chapter?.label, chapter?.group].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Menu {
                Picker("Modo de lectura", selection: $modeRaw) {
                    ForEach(ReaderMode.allCases) { Label($0.title, systemImage: $0.icon).tag($0.rawValue) }
                }
            } label: {
                Image(systemName: mode.icon).font(.headline).padding(10).background(.ultraThinMaterial, in: Circle())
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if mode != .vertical && pages.count > 1 {
                Slider(value: Binding(get: { Double(page) }, set: { page = Int($0.rounded()) }),
                       in: 0...Double(pages.count - 1), step: 1)
                    .tint(AppSection.manga.colors[0])
                    .environment(\.layoutDirection, mode == .pagedRTL ? .rightToLeft : .leftToRight)
            }
            HStack {
                Button { go(-1) } label: { Label("Anterior", systemImage: "chevron.left") }
                    .disabled(!hasPrev)
                Spacer()
                Text("\(min(page + 1, max(pages.count, 1))) / \(pages.count)")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .contentTransition(.numericText())
                    .animation(.snappy, value: page)
                Spacer()
                Button { go(1) } label: { Label("Siguiente", systemImage: "chevron.right").labelStyle(TrailingIconLabelStyle()) }
                    .disabled(!hasNext)
            }
            .font(.subheadline.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal)
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}

/// Página de manga a ancho completo; se adapta al alto real de la imagen.
struct MangaPageImage: View {
    let url: URL
    @State private var image: UIImage?
    @State private var failed = false
    @State private var attempt = 0

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            } else {
                ZStack {
                    Color.white.opacity(0.03)
                    if failed {
                        Button { attempt += 1 } label: { Label("Reintentar", systemImage: "arrow.clockwise") }
                            .buttonStyle(.bordered).tint(.white)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .aspectRatio(0.7, contentMode: .fit)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.25), value: image != nil)
        .task(id: attempt) {
            failed = false
            let img = await ImageLoader.shared.image(for: url, maxWidth: 1600)
            image = img
            failed = img == nil
        }
    }
}

/// Página con pellizco para zoom y doble toque.
struct ZoomablePage: View {
    let url: URL
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    var body: some View {
        MangaPageImage(url: url)
            .scaleEffect(scale)
            .offset(offset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                MagnifyGesture()
                    .onChanged { v in scale = max(1, min(4, lastScale * v.magnification)) }
                    .onEnded { _ in
                        lastScale = scale
                        if scale <= 1.01 { reset() }
                    }
            )
            .simultaneousGesture(
                DragGesture()
                    .onChanged { v in
                        guard scale > 1 else { return }
                        offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
                    }
                    .onEnded { _ in lastOffset = offset },
                including: scale > 1 ? .all : .subviews
            )
            .onTapGesture(count: 2) {
                withAnimation(.snappySpring) {
                    if scale > 1 { reset() } else { scale = 2.5; lastScale = 2.5 }
                }
            }
    }

    private func reset() {
        withAnimation(.snappySpring) {
            scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero
        }
    }
}
