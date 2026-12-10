import SwiftUI
import SwiftData

struct OnlineSongRow: View {
    @Environment(MusicPlayer.self) private var player
    let song: OnlineSong

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(data: nil, url: song.thumbnailURL).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title.romaji).lineLimit(1)
                    .foregroundStyle(player.current?.videoID == song.videoID ? Color.accentColor : .primary)
                Text([song.artist.romaji, song.album?.romaji].compactMap { $0 }.joined(separator: " · ") + (song.title.romaji != song.title ? " · \(song.title)" : ""))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if let d = song.duration {
                Text(d.timeString).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { player.playRadio(from: song) }
        .contextMenu { OnlineSongMenu(song: song) }
    }
}

struct OnlineSongMenu: View {
    @Environment(MusicPlayer.self) private var player
    @Environment(\.modelContext) private var context
    let song: OnlineSong

    var body: some View {
        Button { player.playNext(song.queueItem) } label: { Label("Reproducir a continuación", systemImage: "text.insert") }
        Button { player.addToQueue(song.queueItem) } label: { Label("Añadir a la cola", systemImage: "text.append") }
        Button { player.playRadio(from: song) } label: { Label("Iniciar radio", systemImage: "dot.radiowaves.left.and.right") }
        Button { save() } label: { Label("Guardar en biblioteca", systemImage: "plus.circle") }
        CopyNameButtons(title: song.title, artist: song.artist)
        if YTMAccount.shared.loggedIn {
            Button { YTMAccount.shared.download(song.videoID) } label: {
                Label(YTMAccount.shared.sentToMaster.contains(song.videoID) ? "Ya está en la lista máster" : "Descargar (lista máster)", systemImage: "arrow.down.circle")
            }
            let liked = YTMAccount.shared.isLiked(song.videoID)
            Button { YTMAccount.shared.toggleLike(song.videoID) } label: {
                Label(liked ? "Quitar «Me gusta» en YouTube Music" : "Me gusta en YouTube Music", systemImage: liked ? "hand.thumbsdown" : "hand.thumbsup")
            }
        }
    }

    private func save() {
        let id: String? = song.videoID
        let existing = try? context.fetch(FetchDescriptor<Track>(predicate: #Predicate { $0.videoID == id }))
        guard existing?.isEmpty ?? true else { return }
        context.insert(Track(online: song))
    }
}

/// «Copiar nombre» de una canción: en romaji y, si es distinto, el original en japonés.
struct CopyNameButtons: View {
    let title: String
    let artist: String?

    var body: some View {
        let original = [title, artist].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - ")
        let rom = [title.romaji, artist?.romaji].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " - ")
        Button { UIPasteboard.general.string = rom } label: { Label(rom == original ? "Copiar nombre" : "Copiar nombre (romaji)", systemImage: "doc.on.doc") }
        if rom != original {
            Button { UIPasteboard.general.string = original } label: { Label("Copiar nombre original", systemImage: "character.ja") }
        }
    }
}
