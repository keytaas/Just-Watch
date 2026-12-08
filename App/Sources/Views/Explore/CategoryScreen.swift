import SwiftUI

struct CategoryScreen: View {
    let category: MediaCategory
    @Environment(AppModel.self) private var model
    @State private var items: [MediaItem] = []
    @State private var loaded = false
    @State private var filter = ""
    @State private var sort: Sort = .original

    enum Sort: String, CaseIterable, Identifiable {
        case original = "Original", az = "A–Z", rating = "Puntuación", year = "Año"
        var id: String { rawValue }
    }

    private var shown: [MediaItem] {
        var list = filter.isEmpty ? items : items.filter { $0.title.localizedStandardContains(filter) }
        switch sort {
        case .original: break
        case .az: list.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .rating: list.sort { ($0.rating ?? 0) > ($1.rating ?? 0) }
        case .year: list.sort { ($0.year ?? "") > ($1.year ?? "") }
        }
        return list
    }

    private var locked: Bool { model.section(of: category).isAdult && !model.adultAccessible }

    var body: some View {
        ScrollView {
            if locked {
                LockedView { Task { await model.unlockAdult() } }
            } else if !loaded {
                ProgressView().padding(.top, 80)
            } else if shown.isEmpty {
                EmptyStateView(icon: "tray", title: "Nada por aquí", message: filter.isEmpty ? "Esta categoría está vacía." : "Sin resultados para “\(filter)”.")
            } else {
                ItemGrid(items: shown).padding(.vertical)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filter, prompt: "Filtrar en \(category.name)")
        .toolbar {
            Menu {
                Picker("Ordenar", selection: $sort) {
                    ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                }
            } label: {
                Image(systemName: "arrow.up.arrow.down.circle")
            }
        }
        .animation(.smooth, value: sort)
        .task {
            guard !loaded else { return }
            let result = (try? await model.items(in: category)) ?? []
            withAnimation(.smooth) { items = result; loaded = true }
        }
    }
}
