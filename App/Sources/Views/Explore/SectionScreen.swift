import SwiftUI

struct SectionScreen: View {
    let section: AppSection
    @Environment(AppModel.self) private var model
    @Namespace private var pillNS
    @State private var kindFilter: MediaKind?
    @State private var selected: MediaCategory?
    @State private var items: [MediaItem] = []
    @State private var loading = false

    private var allCategories: [MediaCategory] { model.categories(in: section) }
    private var kinds: [MediaKind] { Array(Set(allCategories.map(\.kind))).sorted { $0.rawValue < $1.rawValue } }
    private var categories: [MediaCategory] {
        guard let kindFilter else { return allCategories }
        return allCategories.filter { $0.kind == kindFilter }
    }
    private var locked: Bool { section.isAdult && model.lockAdult && !model.adultUnlocked }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if section == .manga {
                    if model.adultAccessible {
                        BuiltinSourcesBlock(categories: [.manga])
                    }
                    MangaHomeView()
                } else if locked {
                    LockedView { Task { await model.unlockAdult() } }
                } else if section.isAdult && allCategories.isEmpty {
                    BuiltinSourcesBlock(categories: section == .jav ? [.jav] : [.hentai])
                } else if allCategories.isEmpty {
                    emptyState
                } else {
                    if section.isAdult {
                        BuiltinSourcesBlock(categories: section == .jav ? [.jav] : [.hentai])
                        Text("De sus servidores").font(.title3.bold()).padding(.horizontal)
                    }
                    if kinds.count > 1 { kindPicker }
                    pills
                    if loading && items.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 40)
                    } else if items.isEmpty {
                        EmptyStateView(icon: "tray", title: "Vacío", message: "Esta categoría no tiene contenido.", colors: section.colors)
                    } else {
                        ItemGrid(items: items)
                            .id(selected?.id)
                            .transition(.opacity)
                    }
                }
            }
            .padding(.bottom, 40)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(section.title)
        .navigationBarTitleDisplayMode(.inline)
        .animation(.smooth, value: locked)
        .onAppear { if selected == nil { selected = categories.first } }
        .onChange(of: kindFilter) { _, _ in withAnimation(.snappySpring) { selected = categories.first } }
        .task(id: selected) {
            guard let selected else { return }
            loading = true
            let result = (try? await model.items(in: selected)) ?? []
            withAnimation(.smooth) { items = result }
            loading = false
        }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            section.gradient
            Image(systemName: section.icon)
                .font(.system(size: 140, weight: .bold))
                .foregroundStyle(.white.opacity(0.15))
                .offset(x: 200, y: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text(section.title).font(.system(size: 38, weight: .heavy, design: .rounded))
                Text(section.subtitle).font(.subheadline.weight(.medium)).opacity(0.85)
            }
            .foregroundStyle(.white)
            .padding(20)
        }
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal)
    }

    private var kindPicker: some View {
        Picker("Tipo", selection: $kindFilter) {
            Text("Todo").tag(MediaKind?.none)
            ForEach(kinds, id: \.self) { Text($0.label).tag(MediaKind?.some($0)) }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
    }

    private var pills: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(categories) { cat in
                        let isOn = cat.id == selected?.id
                        Button {
                            withAnimation(.snappySpring) { selected = cat }
                            withAnimation { proxy.scrollTo(cat.id, anchor: .center) }
                        } label: {
                            Text(cat.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .foregroundStyle(isOn ? .white : .white.opacity(0.7))
                                .background {
                                    if isOn {
                                        Capsule().fill(section.gradient).matchedGeometryEffect(id: "pill", in: pillNS)
                                    } else {
                                        Capsule().fill(Theme.surface)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .id(cat.id)
                    }
                }
                .padding(.horizontal)
            }
            .scrollIndicators(.hidden)
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    @ViewBuilder
    private var emptyState: some View {
        if section == .manga {
            EmptyStateView(icon: "book.fill", title: "Manga llegará pronto",
                           message: "Xtream Codes solo trae video. El lector de manga se activará cuando conectes una fuente de manga (p. ej. WebDAV con tus CBZ/PDF).",
                           colors: section.colors)
        } else {
            EmptyStateView(icon: section.icon, title: "Aún no hay nada aquí",
                           message: "Ninguna categoría de tus fuentes cayó en este apartado. Puedes moverlas en Ajustes → Organizar categorías.",
                           colors: section.colors)
        }
    }
}

struct LockedView: View {
    var onUnlock: () -> Void
    @State private var bounce = false

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.system(size: 50, weight: .bold))
                .foregroundStyle(AppSection.hentai.gradient)
                .symbolEffect(.bounce, value: bounce)
            Text("Sección protegida").font(.title3.bold())
            Text("Desbloquea con Face ID o tu código para ver el contenido.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button {
                bounce.toggle()
                onUnlock()
            } label: {
                Label("Desbloquear", systemImage: "faceid")
                    .font(.headline)
                    .padding(.horizontal, 26).padding(.vertical, 13)
                    .background(AppSection.hentai.gradient, in: Capsule())
                    .foregroundStyle(.white)
            }
            .buttonStyle(PressableStyle())
        }
        .padding(40)
        .frame(maxWidth: .infinity)
    }
}
