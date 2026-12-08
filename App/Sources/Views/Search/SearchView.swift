import SwiftUI

struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [MediaItem] = []
    @State private var searching = false
    @State private var kind: MediaKind?

    private var filtered: [MediaItem] {
        guard let kind else { return results }
        return results.filter { $0.kind == kind }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if query.trimmingCharacters(in: .whitespaces).count < 2 {
                        EmptyStateView(icon: "magnifyingglass", title: "Busca en todas tus fuentes",
                                       message: "Películas, series y canales. Escribe al menos 2 letras.")
                            .padding(.top, 60)
                    } else if searching && results.isEmpty {
                        ProgressView("Buscando…").frame(maxWidth: .infinity).padding(.top, 60)
                    } else if results.isEmpty {
                        EmptyStateView(icon: "questionmark.circle", title: "Sin resultados",
                                       message: "No encontramos nada para “\(query)”.")
                            .padding(.top, 60)
                    } else {
                        Picker("Tipo", selection: $kind) {
                            Text("Todo (\(results.count))").tag(MediaKind?.none)
                            ForEach([MediaKind.movie, .series, .live], id: \.self) { k in
                                Text(k.label).tag(MediaKind?.some(k))
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal)
                        ItemGrid(items: Array(filtered.prefix(300)))
                            .id(kind)
                    }
                }
                .padding(.vertical)
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Buscar")
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Títulos, canales…")
            .animation(.smooth, value: results.count)
            .task(id: query) {
                let q = query.trimmingCharacters(in: .whitespaces)
                guard q.count >= 2 else { results = []; return }
                try? await Task.sleep(for: .milliseconds(350))
                guard !Task.isCancelled else { return }
                searching = true
                let found = await model.search(q)
                guard !Task.isCancelled else { return }
                results = found
                searching = false
            }
            .appDestinations()
        }
    }
}
