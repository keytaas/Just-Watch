import SwiftUI

/// Extensiones de otros repositorios de Mangayomi (anime_index.json / index.json), como en el PC.
/// Solo las de JavaScript: las de Dart solo funcionan dentro de Mangayomi. El filtro de menores
/// de la app se aplica igual que a las de JustGet.
@MainActor
@Observable
final class ExternalRepos {
    static let shared = ExternalRepos()

    struct Entry: Codable, Identifiable, Hashable {
        let id: Int
        let name: String
        let lang: String
        let baseUrl: String
        let iconUrl: String?
        let isNsfw: Bool?
        let itemType: Int?
        let isManga: Bool?
        let sourceCodeLanguage: Int?
        let sourceCodeUrl: String
        let version: String
        var repo: String?
        var isAnime: Bool { itemType == 1 || isManga == false }
    }

    var repos: [String] = Store.load([String].self, key: "ext.repos.v1") ?? [] {
        didSet { Store.save(repos, key: "ext.repos.v1") }
    }
    /// Las instaladas (el código está en `folder/<id>.js`).
    private(set) var installed: [Entry] = Store.load([Entry].self, key: "ext.external.v1") ?? [] {
        didSet { Store.save(installed, key: "ext.external.v1") }
    }
    private(set) var available: [Entry] = []
    private(set) var loading = false
    var error: String?

    nonisolated static var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("ext-external", isDirectory: true)
    }

    func code(for id: Int) -> String? {
        try? String(contentsOf: Self.folder.appendingPathComponent("\(id).js"), encoding: .utf8)
    }

    func refresh() async {
        loading = true
        error = nil
        var all: [Entry] = []
        var errs: [String] = []
        for r in repos {
            guard let u = URL(string: r) else { continue }
            do {
                let (data, resp) = try await URLSession.shared.data(from: u)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                var list = try JSONDecoder().decode([Entry].self, from: data)
                for i in list.indices { list[i].repo = r }
                all += list
            } catch {
                errs.append("\(u.host ?? r): \(error.localizedDescription)")
            }
        }
        available = all
        error = errs.isEmpty ? nil : errs.joined(separator: "\n")
        loading = false
    }

    func install(_ e: Entry) async {
        guard e.sourceCodeLanguage != 0 else { error = "«\(e.name)» está escrita en Dart y solo funciona dentro de Mangayomi."; return }
        guard let u = URL(string: e.sourceCodeUrl) else { return }
        do {
            let (data, resp) = try await URLSession.shared.data(from: u)
            guard (resp as? HTTPURLResponse)?.statusCode == 200, let code = String(data: data, encoding: .utf8) else { throw URLError(.badServerResponse) }
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try code.write(to: Self.folder.appendingPathComponent("\(e.id).js"), atomically: true, encoding: .utf8)
            installed.removeAll { $0.id == e.id }
            installed.append(e)
            ExtensionHub.shared.reload()
        } catch {
            self.error = "No se pudo instalar «\(e.name)»: \(error.localizedDescription)"
        }
    }

    func uninstall(_ e: Entry) {
        try? FileManager.default.removeItem(at: Self.folder.appendingPathComponent("\(e.id).js"))
        installed.removeAll { $0.id == e.id }
        ExtensionHub.shared.reload()
    }

    func addRepo(_ url: String) {
        let t = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !repos.contains(t) else { return }
        repos.append(t)
    }
}

struct ExternalReposScreen: View {
    @State private var ext = ExternalRepos.shared
    @State private var newRepo = ""
    @State private var busy: Int?
    @State private var filter = ""

    private var shown: [ExternalRepos.Entry] {
        let f = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return ext.available.filter { f.isEmpty || $0.name.lowercased().contains(f) || $0.lang.lowercased() == f }
    }

    var body: some View {
        Form {
            Section {
                ForEach(ext.repos, id: \.self) { r in
                    Text(r).font(.caption).lineLimit(2)
                        .swipeActions { Button(role: .destructive) { ext.repos.removeAll { $0 == r } } label: { Label("Quitar", systemImage: "trash") } }
                }
                HStack {
                    TextField("https://…/anime_index.json", text: $newRepo)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Button("Añadir") { ext.addRepo(newRepo); newRepo = ""; Task { await ext.refresh() } }
                        .disabled(newRepo.isEmpty)
                }
            } header: {
                Text("Repositorios")
            } footer: {
                Text("Pegue la URL de un anime_index.json o index.json de cualquier repositorio de Mangayomi. Solo funcionan las extensiones de JavaScript. El filtro de contenido con menores siempre está activo.")
            }

            if !ext.installed.isEmpty {
                Section("Instaladas") {
                    ForEach(ext.installed) { e in
                        row(e, installedVersion: e.version)
                            .swipeActions { Button(role: .destructive) { ext.uninstall(e) } label: { Label("Desinstalar", systemImage: "trash") } }
                    }
                }
            }

            Section {
                if ext.loading { ProgressView("Leyendo repositorios…") }
                if let err = ext.error { Text(err).font(.caption).foregroundStyle(.orange) }
                ForEach(shown) { e in
                    let inst = ext.installed.first { $0.id == e.id }
                    HStack {
                        row(e, installedVersion: inst?.version)
                        Spacer()
                        if e.sourceCodeLanguage == 0 {
                            Text("Solo Mangayomi").font(.caption2).foregroundStyle(.secondary)
                        } else if busy == e.id {
                            ProgressView()
                        } else if inst == nil || inst!.version != e.version {
                            Button(inst == nil ? "Instalar" : "Actualizar") {
                                busy = e.id
                                Task { await ext.install(e); busy = nil }
                            }
                            .buttonStyle(.borderedProminent).controlSize(.small)
                        } else {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                    }
                }
            } header: {
                Text("Disponibles (\(shown.count))")
            }
        }
        .searchable(text: $filter, prompt: "Nombre o idioma (es, en…)")
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("Otros repositorios")
        .task { if ext.available.isEmpty && !ext.repos.isEmpty { await ext.refresh() } }
        .refreshable { await ext.refresh() }
    }

    private func row(_ e: ExternalRepos.Entry, installedVersion: String?) -> some View {
        HStack(spacing: 10) {
            RemoteImage(url: e.iconUrl.flatMap(URL.init(string:)), placeholderIcon: "puzzlepiece.extension")
                .frame(width: 32, height: 32).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("\(e.lang.uppercased()) · \(e.isAnime ? "Anime" : "Manga") · v\(e.version)\(e.isNsfw == true ? " · +18" : "")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
