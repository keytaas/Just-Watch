import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false
    @State private var showGlobal = false

    private var favorites: [MediaItem] { model.favorites.filter { !model.isHidden($0) } }
    private var extFavorites: [SavedEntry] { model.extFavorites.filter { !model.isHidden($0) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    if !model.continueWatching.isEmpty { ContinueWatchingRow() }
                    if !model.continueReading.isEmpty || !model.mangaFavorites.isEmpty {
                        let following = model.mangaFavorites.filter { !model.isMangaHidden($0) }
                        if !following.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Manga que sigue").font(.title3.bold()).padding(.horizontal)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 12) {
                                        ForEach(following) { m in
                                            NavigationLink(value: m) { MangaCard(manga: m) }.buttonStyle(PressableStyle())
                                        }
                                    }
                                    .padding(.horizontal)
                                }
                            }
                        }
                    }
                    PlaylistsShelf()
                    if !extFavorites.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Favoritos de fuentes integradas").font(.title3.bold()).padding(.horizontal)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(alignment: .top, spacing: 14) {
                                    ForEach(Array(extFavorites.enumerated()), id: \.element.id) { i, e in
                                        SavedEntryLink(entry: e) { SavedCard(entry: e) }
                                            .buttonStyle(PressableStyle())
                                            .staggered(i)
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }
                    if favorites.isEmpty && extFavorites.isEmpty {
                        EmptyStateView(icon: "heart", title: "Tu lista está vacía",
                                       message: "Toca el corazón en cualquier título para guardarlo aquí.")
                            .padding(.top, 40)
                    } else if !favorites.isEmpty {
                        Text("Favoritos").font(.title3.bold()).padding(.horizontal)
                        ItemGrid(items: favorites)
                    }
                }
                .padding(.vertical)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Mi biblioteca")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { DownloadsScreen() } label: { Image(systemName: "arrow.down.circle") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape.fill") }
                }
            }

            .sheet(isPresented: $showSettings) { SettingsView() }
            .animation(.smooth, value: model.favorites)
            .animation(.smooth, value: model.extFavorites)
            .animation(.smooth, value: model.playlists)
            .appDestinations()
        }
    }
}
