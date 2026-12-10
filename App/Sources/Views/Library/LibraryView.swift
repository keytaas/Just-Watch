import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @State private var showSettings = false
    @State private var showGlobal = false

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
                    let liked = model.likedEntries
                    if liked.isEmpty {
                        EmptyStateView(icon: "heart", title: "Tu lista está vacía",
                                       message: "Toca el corazón en cualquier título para guardarlo aquí.")
                            .padding(.top, 40)
                    } else {
                        Text("Me gusta").font(.title3.bold()).padding(.horizontal)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 108, maximum: 170), spacing: 14)], spacing: 18) {
                            ForEach(liked) { e in
                                SavedEntryLink(entry: e) { SavedCard(entry: e, width: nil, tag: model.sourceTag(of: e)) }
                                    .buttonStyle(PressableStyle())
                            }
                        }
                        .padding(.horizontal)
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
                ToolbarItem(placement: .topBarLeading) {
                    NavigationLink { AniListScreen() } label: { Image(systemName: "star.circle") }
                }
                ToolbarItem(placement: .topBarLeading) {
                    // Lo descargado en este iPhone, para leer o ver sin internet.
                    NavigationLink { OfflineLibraryScreen() } label: { Image(systemName: "arrow.down.circle") }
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
