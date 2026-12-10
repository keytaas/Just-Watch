import SwiftUI

struct QueueView: View {
    @Environment(MusicPlayer.self) private var player

    var body: some View {
        NavigationStack {
            List {
                if let cur = player.current {
                    Section("Sonando") {
                        row(cur)
                    }
                }
                Section("A continuación") {
                    ForEach(player.upNext) { item in
                        row(item).onTapGesture { player.jump(to: item) }
                    }
                    .onDelete { player.removeFromUpNext(at: $0) }
                    .onMove { player.moveUpNext(from: $0, to: $1) }
                }
            }
            .navigationTitle("Cola")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { EditButton() }
        }
    }

    private func row(_ item: QueueItem) -> some View {
        HStack(spacing: 12) {
            ArtworkView(item: item).frame(width: 40, height: 40)
            VStack(alignment: .leading) {
                Text(item.title.romaji).lineLimit(1)
                Text(item.artist.romaji).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(Rectangle())
    }
}
