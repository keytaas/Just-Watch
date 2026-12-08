import SwiftUI

struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var placeholderIcon: String = "film"

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
            } else if failed || url == nil {
                ZStack {
                    LinearGradient(colors: [Color.white.opacity(0.08), Color.white.opacity(0.03)], startPoint: .top, endPoint: .bottom)
                    Image(systemName: placeholderIcon)
                        .font(.title2)
                        .foregroundStyle(.white.opacity(0.25))
                }
            } else {
                ShimmerView()
            }
        }
        .animation(.easeOut(duration: 0.35), value: image != nil)
        .task(id: url) {
            guard let url else { return }
            failed = false
            let loaded = await ImageLoader.shared.image(for: url)
            image = loaded
            failed = loaded == nil
        }
    }
}

struct ShimmerView: View {
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { geo in
            Rectangle()
                .fill(Color.white.opacity(0.06))
                .overlay(
                    LinearGradient(colors: [.clear, .white.opacity(0.12), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.7)
                        .offset(x: phase * geo.size.width * 1.4)
                )
                .clipped()
        }
        .onAppear {
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1 }
        }
    }
}
