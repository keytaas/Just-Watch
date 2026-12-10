import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            if model.sources.isEmpty {
                WelcomeView().transition(.opacity)
            } else {
                MainTabView().transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.5), value: model.sources.isEmpty)
        .task { await model.refresh() }
        .task { model.refreshWidget() }
        .onOpenURL { url in
            if url.scheme == "justplay" { model.tab = 0 }   // el widget abre «Inicio» (Continuar viendo)
        }
        .task {
            SyncCenter.shared.attach(model)
            await SyncCenter.shared.syncNow()
            await AiringAlerts.refresh(showAdult: model.showAdult)
            await MangaAlerts.check(model: model)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                model.adultUnlocked = false
                SyncCenter.shared.flush()
            }
            if phase == .active {
                SyncCenter.shared.wake()
                Task {
                    await AiringAlerts.refresh(showAdult: model.showAdult)
                    await MangaAlerts.check(model: model)
                }
            }
        }
    }
}

struct MainTabView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.tab) {
            HomeView()
                .tabItem { Label("Inicio", systemImage: "house.fill") }.tag(0)
            ExploreHub()
                .tabItem { Label("Explorar", systemImage: "square.grid.2x2.fill") }.tag(1)
            MusicRootView()
                .tabItem { Label("Música", systemImage: "music.note") }.tag(4)
            GlobalSearchView(showsClose: false)
                .tabItem { Label("Buscar", systemImage: "magnifyingglass") }.tag(2)
            LibraryView()
                .tabItem { Label("Mi biblioteca", systemImage: "books.vertical.fill") }.tag(3)
        }
        .sensoryFeedback(.selection, trigger: model.tab)
        .modifier(MusicHost())
    }
}

/// Destinos de navegación compartidos por todas las pestañas.
struct AppDestinations: ViewModifier {
    func body(content: Content) -> some View {
        content
            .navigationDestination(for: MediaItem.self) { DetailView(item: $0) }
            .navigationDestination(for: AppSection.self) { SectionScreen(section: $0) }
            .navigationDestination(for: MediaCategory.self) { CategoryScreen(category: $0) }
            .navigationDestination(for: MangaSummary.self) { MangaDetailView(manga: $0) }
            .navigationDestination(for: MangaList.self) { MangaListScreen(list: $0) }
            .navigationDestination(for: PlaylistRoute.self) { UserPlaylistScreen(id: $0.id) }
            .navigationDestination(for: ExtRoute.self) { route in
                switch route {
                case .source(let e): ExtSourceScreen(ext: e)
                case .detail(let e, let item): ExtDetailScreen(ext: e, item: item)
                }
            }
    }
}

extension View {
    func appDestinations() -> some View { modifier(AppDestinations()) }
}
