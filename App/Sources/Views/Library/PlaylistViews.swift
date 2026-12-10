import SwiftUI

/// Navegación a una lista propia.
struct PlaylistRoute: Hashable { let id: UUID }

// MARK: - Botones

/// Corazón para los elementos de las fuentes integradas (anime, H, JAV, manga).
struct ExtFavoriteButton: View {
    let ext: ExtensionInfo
    let item: ExtItem
    @Environment(AppModel.self) private var model

    var body: some View {
        let fav = model.isExtFavorite(ext, item)
        Button { withAnimation(.snappySpring) { model.toggleExtFavorite(ext, item) } } label: {
            Image(systemName: fav ? "heart.fill" : "heart")
                .foregroundStyle(fav ? Theme.accent : .white)
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: fav)
                .padding(8)
                .background(.ultraThinMaterial, in: Circle())
        }
        .sensoryFeedback(.impact(weight: .light), trigger: fav)
    }
}

/// Menú «Añadir a lista»: marca o desmarca listas, o crea una nueva con el elemento.
struct AddToPlaylistButton: View {
    let entry: SavedEntry
    @Environment(AppModel.self) private var model
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        let inAny = model.playlists.contains { model.playlist($0.id, contains: entry) }
        Menu {
            Section("Añadir a lista") {
                ForEach(model.playlists) { list in
                    Button {
                        withAnimation(.snappySpring) { model.togglePlaylist(list.id, entry: entry) }
                    } label: {
                        if model.playlist(list.id, contains: entry) {
                            Label(list.name, systemImage: "checkmark")
                        } else {
                            Text(list.name)
                        }
                    }
                }
            }
            Button { showNew = true } label: { Label("Nueva lista…", systemImage: "plus") }
        } label: {
            Image(systemName: inAny ? "text.badge.checkmark" : "text.badge.plus")
                .foregroundStyle(inAny ? Theme.accent : .white)
                .contentTransition(.symbolEffect(.replace))
                .padding(8)
                .background(.ultraThinMaterial, in: Circle())
        }
        .sensoryFeedback(.success, trigger: inAny)
        .alert("Nueva lista", isPresented: $showNew) {
            TextField("Nombre", text: $newName)
            Button("Crear") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { withAnimation(.snappySpring) { model.createPlaylist(name, with: entry) } }
                newName = ""
            }
            Button("Cancelar", role: .cancel) { newName = "" }
        }
    }
}

// MARK: - Tarjetas

/// Portada de una entrada guardada (pide cabeceras si viene de una fuente integrada).
struct SavedThumb: View {
    let entry: SavedEntry
    @State private var headers: [String: String] = [:]
    @State private var ready = false

    var body: some View {
        ZStack {
            if ready { HeaderImage(url: entry.imageURL, headers: headers, maxWidth: 300) } else { ShimmerView() }
        }
        .task(id: entry.id) {
            if entry.kind == .ext, let id = entry.extID,
               let ext = ExtensionHub.shared.builtins.first(where: { $0.id == id }) {
                headers = await ExtensionHub.shared.headers(for: ext)
            }
            ready = true
        }
    }
}

/// Enlace a la pantalla correcta según el tipo de entrada.
struct SavedEntryLink<Label: View>: View {
    let entry: SavedEntry
    @ViewBuilder let label: () -> Label

    var body: some View {
        switch entry.kind {
        case .media:
            if let m = entry.media { NavigationLink(value: m, label: label) } else { label() }
        case .manga:
            if let m = entry.manga { NavigationLink(value: m, label: label) } else { label() }
        case .ext:
            if let id = entry.extID, let it = entry.extItem,
               let ext = ExtensionHub.shared.builtins.first(where: { $0.id == id }) {
                NavigationLink(value: ExtRoute.detail(ext, it), label: label)
            } else { label() }
        }
    }
}

struct SavedCard: View {
    let entry: SavedEntry
    var width: CGFloat? = 120
    /// Fuente de donde viene (pequeña etiqueta arriba).
    var tag: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SavedThumb(entry: entry)
                .aspectRatio(2 / 3, contentMode: .fit)
                .frame(width: width)
                .overlay(alignment: .topLeading) {
                    if let tag, !tag.isEmpty {
                        Text(tag).font(.system(size: 9, weight: .bold)).lineLimit(1)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.black.opacity(0.65), in: Capsule())
                            .padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 5)
            Text(entry.title)
                .font(.caption.weight(.semibold))
                .lineLimit(2)
                .frame(width: width, alignment: .leading)
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Mi lista

/// Fila horizontal de listas propias con botón para crear una nueva.
struct PlaylistsShelf: View {
    @Environment(AppModel.self) private var model
    @State private var showNew = false
    @State private var newName = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Mis listas").font(.title3.bold())
                Spacer()
                Button { showNew = true } label: {
                    Label("Nueva", systemImage: "plus")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Theme.accent.opacity(0.2), in: Capsule())
                }
            }
            .padding(.horizontal)

            if model.playlists.isEmpty {
                Text("Cree una lista y añada títulos con el botón de lista en cada ficha.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 14) {
                        ForEach(Array(model.playlists.enumerated()), id: \.element.id) { i, list in
                            NavigationLink(value: PlaylistRoute(id: list.id)) { PlaylistTile(list: list) }
                                .buttonStyle(PressableStyle())
                                .staggered(i)
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
        .alert("Nueva lista", isPresented: $showNew) {
            TextField("Nombre", text: $newName)
            Button("Crear") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { withAnimation(.snappySpring) { model.createPlaylist(name) } }
                newName = ""
            }
            Button("Cancelar", role: .cancel) { newName = "" }
        }
    }
}

private struct PlaylistTile: View {
    let list: UserPlaylist
    @Environment(AppModel.self) private var model

    var body: some View {
        let visible = list.entries.filter { !model.isHidden($0) }
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.accent.opacity(0.7), .purple.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing))
                if let first = visible.first {
                    SavedThumb(entry: first)
                        .overlay(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom))
                } else {
                    Image(systemName: "list.bullet.rectangle.portrait.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.6))
                }
            }
            .frame(width: 150, height: 150)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: .black.opacity(0.35), radius: 8, y: 5)
            Text(list.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text("\(visible.count) títulos").font(.caption).foregroundStyle(.secondary)
        }
        .frame(width: 150, alignment: .leading)
        .foregroundStyle(.white)
    }
}

/// Pantalla de una lista: quitar, reordenar, renombrar y borrar.
struct UserPlaylistScreen: View {
    let id: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var showRename = false
    @State private var newName = ""
    @State private var confirmDelete = false

    private var list: UserPlaylist? { model.playlists.first { $0.id == id } }

    var body: some View {
        Group {
            if let list {
                let entries = list.entries
                List {
                    ForEach(entries) { entry in
                        if model.isHidden(entry) {
                            HStack {
                                Image(systemName: "lock.fill").foregroundStyle(.secondary)
                                Text("Contenido +18 bloqueado").foregroundStyle(.secondary)
                            }
                            .listRowBackground(Theme.surface)
                        } else {
                            SavedEntryLink(entry: entry) {
                                HStack(spacing: 12) {
                                    SavedThumb(entry: entry)
                                        .frame(width: 54, height: 78)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(entry.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                                        Text(kindLabel(entry)).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .listRowBackground(Theme.surface)
                        }
                    }
                    .onDelete { model.removeEntries(id, at: $0) }
                    .onMove { model.moveEntries(id, from: $0, to: $1) }
                }
                .scrollContentBackground(.hidden)
                .overlay {
                    if entries.isEmpty {
                        ContentUnavailableView("Lista vacía", systemImage: "list.bullet",
                                               description: Text("Abra cualquier título y toque el botón de lista para añadirlo."))
                    }
                }
                .navigationTitle(list.name)
            } else {
                ContentUnavailableView("Lista borrada", systemImage: "trash")
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newName = list?.name ?? ""; showRename = true } label: { Label("Renombrar", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Borrar lista", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("Renombrar lista", isPresented: $showRename) {
            TextField("Nombre", text: $newName)
            Button("Guardar") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { model.renamePlaylist(id, to: name) }
            }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("¿Borrar esta lista?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Borrar", role: .destructive) { model.deletePlaylist(id); dismiss() }
        }
        .animation(.smooth, value: list?.entries)
    }

    private func kindLabel(_ e: SavedEntry) -> String {
        switch e.kind {
        case .media:
            switch e.media?.kind {
            case .movie: return "Película"
            case .series: return "Serie"
            case .live: return "Canal"
            default: return "Vídeo"
            }
        case .manga: return "Manga"
        case .ext:
            switch e.extCategory {
            case "jav": return "JAV"
            case "manga": return "Manga +18"
            case "hentai": return "Hentai"
            default: return "Anime"
            }
        }
    }
}
