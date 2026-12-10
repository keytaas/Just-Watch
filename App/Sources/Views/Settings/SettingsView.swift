import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showPicker = false
    @State private var confirmDelete: SourceConfig?

    var body: some View {
        @Bindable var model = model
        @Bindable var saver = DataSaver.shared
        NavigationStack {
            Form {
                Section {
                    NavigationLink { DownloadsScreen() } label: {
                        HStack {
                            Label("Descargas a su PC", systemImage: "arrow.down.circle.fill")
                            Spacer()
                            if DownloadManager.shared.active > 0 {
                                Text("\(DownloadManager.shared.active)").font(.caption.bold())
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .background(Theme.accent, in: Capsule())
                            }
                        }
                    }
                }
                Section {
                    Toggle("Ahorrar datos también en Wi-Fi", isOn: $saver.always)
                    LabeledContent("Ahora", value: saver.isOn ? (saver.always ? "Activo" : "Activo · datos móviles") : "Apagado")
                } header: {
                    Text("Ahorro de datos")
                } footer: {
                    Text("Se enciende solo con datos móviles o con «Datos reducidos» de iOS. Con él: vídeo a unos 480p, música en calidad baja, manga ligero, portadas más pequeñas y sin precargar la siguiente canción. Las descargas a su PC no cambian.")
                }

                Section("Fuentes") {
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

                SyncSettingsSection()

                AniListSettingsSection()

                PrivateRepoSection()

                Section {
                    Toggle("Mostrar sección H", isOn: $model.showAdult.animation())
                    if model.showAdult {
                        Toggle("Proteger con Face ID", isOn: $model.lockAdult.animation())
                        Toggle("Mostrar H en Inicio", isOn: $model.adultOnHome.animation())
                    }
                } header: {
                    Text("Contenido +18")
                } footer: {
                    Text("Con la protección activa, la sección H se vuelve a bloquear cada vez que sales de la app.")
                }

                Section {
                    Picker("Idioma", selection: $model.mangaLanguage) {
                        ForEach(MangaLanguage.allCases) { Text($0.title).tag($0) }
                    }
                    Toggle("Ahorro de datos (imágenes más ligeras)", isOn: $model.mangaDataSaver)
                    if !model.readChapters.isEmpty || !model.mangaProgress.isEmpty {
                        Button("Borrar historial de lectura", role: .destructive) {
                            withAnimation { model.readChapters = []; model.mangaProgress = [] }
                        }
                    }
                } header: {
                    Text("Manga · MangaDex")
                } footer: {
                    Text("El manga +18 sigue los mismos ajustes que la sección H.")
                }

                Section {
                    NavigationLink { CategoryMappingView() } label: {
                        Label("Organizar categorías", systemImage: "square.stack.3d.up.fill")
                    }
                } footer: {
                    Text("Las categorías se reparten solas por su nombre (anime, hentai, manga…). Aquí puedes mover cualquiera a otro apartado.")
                }

                if !model.errors.isEmpty {
                    Section("Avisos de la última carga") {
                        ForEach(model.errors, id: \.self) { Text($0).font(.footnote).foregroundStyle(.orange) }
                    }
                }

                Section("Almacenamiento") {
                    Button("Vaciar caché de imágenes") { Task { await model.clearImageCache() } }
                    Button("Borrar historial de reproducción", role: .destructive) { withAnimation { model.progress = [] } }
                }

                Section {
                    HStack {
                        AppLogo(size: 40)
                        VStack(alignment: .leading) {
                            Text("JustWatch").font(.headline)
                            Text("Versión \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–")")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Ajustes")
            .sheet(isPresented: $showPicker) { SourcePickerView() }
            .confirmationDialog("¿Eliminar esta fuente?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }), presenting: confirmDelete) { source in
                Button("Eliminar \(source.name)", role: .destructive) { withAnimation { model.removeSource(source) } }
            }
        }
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
