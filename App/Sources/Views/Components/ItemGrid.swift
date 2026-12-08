import SwiftUI

struct ItemGrid: View {
    let items: [MediaItem]

    private var columns: [GridItem] {
        let live = items.first?.kind == .live
        return [GridItem(.adaptive(minimum: live ? 150 : 108, maximum: live ? 240 : 170), spacing: 14)]
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: 18) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                NavigationLink(value: item) {
                    PosterCard(item: item, width: nil)
                }
                .buttonStyle(PressableStyle())
                .staggered(index)
            }
        }
        .padding(.horizontal)
    }
}
