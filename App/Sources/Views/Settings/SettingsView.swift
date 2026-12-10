import SwiftUI

/// Ajustes por apartados, como en el PC: Fuentes, Descargas, Jellyfin, AniList y +18, Manga y Almacenamiento.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("splash.sound") private var splashSound = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { SourcesSettings() } label: {
                        row("Fuentes", "server.rack", "\(model.sources.count) servidores · extensiones")
                    }
                    NavigationLink { DownloadSettings() } label: {
                        HStack {
                            row("Descargas y datos", "arrow.down.circle.fill", "Descargas y ahorro de datos")
                            if DownloadManager.shared.active > 0 {
                                Text("\(DownloadManager.shared.active)").font(.caption.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(Theme.accent, in: Capsule())
                            }
                        }
                    }
                    NavigationLink { PlayerSettings() } label: {
                        row("Reproductor", "captions.bubble.fill", "Subtítulos y audio preferidos")
                    }
                    NavigationLink { JellyfinSettings() } label: {
                        row("Jellyfin", "externaldrive.connected.to.line.below.fill", "Servidor, biblioteca y sincronización con el PC")
                    }
                    NavigationLink { AccountSettings() } label: {
                        row("AniList y +18", "person.crop.circle.fill", "Cuenta, seguimiento y contenido adulto")
                    }
                    NavigationLink { MangaSettings() } label: {
                        row("Manga", "book.fill", "Idioma, ahorro de datos e historial")
                    }
                    NavigationLink { StorageSettings() } label: {
                        row("Almacenamiento", "internaldrive.fill", "Caché e historial")
                    }
                }

                Section {
                    Toggle("Sonidito al abrir la app", isOn: $splashSound)
                } footer: {
                    HStack(spacing: 10) {
                        ChibiView(mood: .smile, height: 64)
                        Text("Just-Play, a su servicio ✧")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
                }

                if !model.errors.isEmpty {
                    Section("Avisos de la última carga") {
                        ForEach(model.errors, id: \.self) { Text($0).font(.footnote).foregroundStyle(.orange) }
                    }
                }

                Section {
                    HStack {
                        AppLogo(size: 40)
                        VStack(alignment: .leading) {
                            Text("Just-Play").font(.headline)
                            Text("Versión \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .settingsStyle("Ajustes")
        }
    }

    private func row(_ title: String, _ icon: String, _ sub: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.bold())
                .frame(width: 32, height: 32)
                .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .foregroundStyle(.white)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold))
                Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

private extension View {
    func settingsStyle(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle(title)
    }
}

private struct SourcesSettings: View {
    @Environment(AppModel.self) private var model
    @State private var showPicker = false
    @State private var confirmDelete: SourceConfig?

    var body: some View {
        Form {
            Section("Servidores") {
                ForEach(model.sources) { source in
                    HStack(spacing: 12) {
                        Image(systemName: source.kind.icon)
                            .frame(width: 36, height: 36)
                            .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        VStack(alignment: .leading) {
                            Text(source.name).font(.body.weight(.semibold))
                            Text("\(source.kind.title) · \(source.displayHost)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { confirmDelete = source } label: { Label("Eliminar", systemImage: "trash") }
                    }
                }
                Button { showPicker = true } label: { Label("Agregar fuente", systemImage: "plus.circle.fill") }
                Button {
                    Task { await model.refresh(force: true) }
                } label: {
                    HStack {
                        Label("Recargar catálogo", systemImage: "arrow.clockwise")
                        Spacer()
                        if model.isLoading { ProgressView() }
                    }
                }
            }

            PrivateRepoSection()

            Section {
                NavigationLink { ExternalReposScreen() } label: {
                    Label("Extensiones de otros repositorios", systemImage: "puzzlepiece.extension.fill")
                }
            } footer: {
                Text("Repositorios de Mangayomi (anime_index.json / index.json), como en el PC.")
            }

            Section {
                NavigationLink { CategoryMappingView() } label: {
                    Label("Organizar categorías", systemImage: "square.stack.3d.up.fill")
                }
            } footer: {
                Text("Las categorías se reparten solas por su nombre (anime, hentai, manga…). Aquí puedes mover cualquiera a otro apartado.")
            }
        }
        .settingsStyle("Fuentes")
        .sheet(isPresented: $showPicker) { SourcePickerView() }
        .confirmationDialog("¿Eliminar esta fuente?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), presenting: confirmDelete) { source in
            Button("Eliminar \(source.name)", role: .destructive) { withAnimation { model.removeSource(source) } }
        }
    }
}

private struct DownloadSettings: View {
    var body: some View {
        @Bindable var saver = DataSaver.shared
        Form {
            Section {
                NavigationLink { DownloadsScreen() } label: {
                    Label("Descargas a su PC", systemImage: "arrow.down.circle.fill")
                }
            } footer: {
                Text("Carpeta de destino, cola y descargas en curso.")
            }
            Section {
                Picker("Ahorro de datos", selection: $saver.mode) {
                    ForEach(DataSaver.Mode.allCases) { Text($0.label).tag($0) }
                }
                LabeledContent("Ahora", value: saver.isOn ? (saver.mode == .on ? "Activo" : "Activo · datos móviles") : (saver.mode == .auto ? "Apagado · Wi-Fi" : "Apagado"))
            } header: {
                Text("Ahorro de datos")
            } footer: {
                Text("Uno solo para toda la app. En automático se enciende con datos móviles o con «Datos reducidos» de iOS. Con él: vídeo a unos 480p, música en calidad baja, manga ligero, portadas más pequeñas y sin precargar la siguiente canción. Las descargas no cambian: siempre en calidad completa.")
            }
        }
        .settingsStyle("Descargas")
    }
}

private struct JellyfinSettings: View {
    @Environment(AppModel.self) private var model
    @State private var refreshing = false
    @State private var refreshed = false

    private var servers: [SourceConfig] { model.sources.filter { $0.kind == .jellyfin } }

    var body: some View {
        Form {
            Section {
                if servers.isEmpty {
                    Text("Añada su Jellyfin en «Fuentes».").foregroundStyle(.secondary)
                }
                ForEach(servers) { s in
                    LabeledContent(s.name, value: s.displayHost)
                }
                if !servers.isEmpty {
                    Button {
                        refreshing = true
                        Task {
                            await JellyfinRefresher.refreshAll()
                            refreshing = false
                            refreshed = true
                        }
                    } label: {
                        HStack {
                            Label(refreshed ? "Escaneo pedido" : "Escanear bibliotecas", systemImage: refreshed ? "checkmark.circle" : "arrow.clockwise.circle")
                            Spacer()
                            if refreshing { ProgressView() }
                        }
                    }
                    .disabled(refreshing)
                }
            } header: {
                Text("Servidor")
            } footer: {
                Text("Jellyfin no solo da películas y series: guarda «Continuar viendo», «Mi lista» y su sesión de AniList para compartirlos con el PC.")
            }
            SyncSettingsSection()
        }
        .settingsStyle("Jellyfin")
    }
}

private struct AccountSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            AniListSettingsSection()
            Section {
                Toggle("Mostrar contenido +18", isOn: $model.showAdult.animation())
                if model.showAdult {
                    Toggle("Proteger con Face ID", isOn: $model.lockAdult.animation())
                    Toggle("Mostrar Hentai en Inicio", isOn: $model.adultOnHome.animation())
                }
            } header: {
                Text("Contenido +18")
            } footer: {
                Text("Con la protección activa, Hentai, Hentai manga y JAV se vuelven a bloquear cada vez que sale de la app.")
            }
        }
        .settingsStyle("AniList y +18")
    }
}

private struct MangaSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("Idioma", selection: $model.mangaLanguage) {
                    ForEach(MangaLanguage.allCases) { Text($0.title).tag($0) }
                }
                LabeledContent("Ahorro de datos", value: "En Ajustes › Descargas y datos")
                if !model.readChapters.isEmpty || !model.mangaProgress.isEmpty {
                    Button("Borrar historial de lectura", role: .destructive) {
                        withAnimation { model.readChapters = []; model.mangaProgress = [] }
                    }
                }
            } header: {
                Text("MangaDex")
            } footer: {
                Text("El manga +18 sigue los mismos ajustes que el resto del contenido +18.")
            }
        }
        .settingsStyle("Manga")
    }
}

private struct StorageSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section {
                Button("Vaciar caché de imágenes") { Task { await model.clearImageCache() } }
                Button("Borrar historial de reproducción", role: .destructive) { withAnimation { model.progress = [] } }
            }
        }
        .settingsStyle("Almacenamiento")
    }
}

struct CategoryMappingView: View {
    @Environment(AppModel.self) private var model
    @State private var filter = ""

    private var categories: [MediaCategory] {
        let all = model.allCategories
        return filter.isEmpty ? all : all.filter { $0.name.localizedStandardContains(filter) }
    }

    var body: some View {
        List {
            ForEach(AppSection.allCases) { section in
                let cats = categories.filter { model.section(of: $0) == section }
                if !cats.isEmpty {
                    Section {
                        ForEach(cats) { cat in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cat.name).lineLimit(1)
                                    Text("\(cat.kind.label) · \(model.sourceName(for: cat.sourceID))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Menu {
                                    ForEach(AppSection.allCases) { target in
                                        Button {
                                            withAnimation(.snappySpring) { model.overrides[cat.id] = target }
                                        } label: {
                                            Label(target.title, systemImage: target == section ? "checkmark" : target.icon)
                                        }
                                    }
                                    if model.overrides[cat.id] != nil {
                                        Divider()
                                        Button("Automático") { withAnimation(.snappySpring) { model.overrides[cat.id] = nil } }
                                    }
                                } label: {
                                    Image(systemName: section.icon)
                                        .foregroundStyle(.white)
                                        .frame(width: 32, height: 32)
                                        .background(section.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                        }
                    } header: {
                        Label("\(section.title) (\(cats.count))", systemImage: section.icon)
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Organizar categorías")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filter, prompt: "Buscar categoría")
    }
}
