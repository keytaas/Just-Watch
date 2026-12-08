import SwiftUI

struct MusicSearchView: View {
    @Environment(MusicPlayer.self) private var player
    @State private var query = ""
    @State private var results: [OnlineSong] = []
    @State private var suggestions: [String] = []
    @State private var isSearching = false
    @State private var error: String?
    @AppStorage("recentSearches") private var recentRaw = ""

    private var recents: [String] { recentRaw.split(separator: "\n").map(String.init) }

    var body: some View {
        List {
            if let error {
                Text(error).foregroundStyle(.red).font(.footnote)
            }
            if results.isEmpty && !isSearching {
                if !query.isEmpty && !suggestions.isEmpty {
                    Section {
                        ForEach(suggestions, id: \.self) { s in
                            Button { query = s; Task { await run() } } label: {
                                Label(s, systemImage: "magnifyingglass")
                            }
                        }
                    }
                } else if query.isEmpty && !recents.isEmpty {
                    Section("Búsquedas recientes") {
                        ForEach(recents, id: \.self) { s in
                            Button { query = s; Task { await run() } } label: {
                                Label(s, systemImage: "clock.arrow.circlepath")
                            }
                        }
                        Button("Borrar historial", role: .destructive) { recentRaw = "" }
                    }
                }
            }
            if !results.isEmpty {
                Section {
                    ForEach(results) { OnlineSongRow(song: $0) }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if isSearching { ProgressView() }
            else if query.isEmpty && recents.isEmpty && results.isEmpty {
                ContentUnavailableView("Busque cualquier canción", systemImage: "magnifyingglass",
                                       description: Text("Artistas, canciones o álbumes de YouTube Music."))
            }
        }
        .navigationTitle("Buscar")
        .searchable(text: $query, prompt: "Canciones, artistas…")
        .onSubmit(of: .search) { Task { await run() } }
        .task(id: query) {
            if query.isEmpty { results = []; suggestions = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            suggestions = (try? await InnerTube.shared.suggestions(query)) ?? []
        }
    }

    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        isSearching = true
        error = nil
        defer { isSearching = false }
        do {
            results = try await InnerTube.shared.search(q)
            if results.isEmpty { error = "Sin resultados para «\(q)»." }
            recentRaw = ([q] + recents.filter { $0 != q }).prefix(10).joined(separator: "\n")
        } catch {
            self.error = error.localizedDescription
        }
    }
}
