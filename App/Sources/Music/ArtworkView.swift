import SwiftUI

struct ArtworkView: View {
    let data: Data?
    var url: URL? = nil
    var cornerRadius: CGFloat = 6

    init(data: Data?, url: URL? = nil, cornerRadius: CGFloat = 6) {
        self.data = data
        self.url = url
        self.cornerRadius = cornerRadius
    }

    init(item: QueueItem?, cornerRadius: CGFloat = 6) {
        self.init(data: item?.artwork, url: item?.artworkURL, cornerRadius: cornerRadius)
    }

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private var placeholder: some View {
        ZStack {
            LinearGradient(colors: [.pink.opacity(0.6), .purple.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.note").font(.title2).foregroundStyle(.white.opacity(0.9))
        }
    }
}

extension Double {
    var timeString: String {
        guard isFinite, self >= 0 else { return "0:00" }
        let s = Int(self)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
