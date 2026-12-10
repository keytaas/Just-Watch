import SwiftUI

struct HeroCarousel: View {
    @Environment(AppModel.self) private var model
    @State private var index = 0
    @State private var playing: PlaybackRequest?
    private let timer = Timer.publish(every: 6, on: .main, in: .common).autoconnect()
    private let height: CGFloat = 520

    var body: some View {
        ZStack(alignment: .bottom) {
            if model.featured.isEmpty {
                ZStack {
                    AnimatedBackground()
                    VStack(spacing: 10) {
                        AppLogo(size: 70)
                        Text("JustWatch").font(.system(size: 30, weight: .heavy, design: .rounded))
                        if model.isLoading { ProgressView().tint(.white).padding(.top, 6) }
                    }
                }
            } else {
                TabView(selection: $index) {
                    ForEach(Array(model.featured.enumerated()), id: \.element.id) { i, item in
                        HeroPage(item: item) {
                            if let url = item.streamURL, url.scheme?.hasPrefix("http") == true {
                                playing = PlaybackRequest(key: item.id, url: url, title: item.title, item: item)
                            }
                        }
                        .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))

                HStack(spacing: 6) {
                    ForEach(model.featured.indices, id: \.self) { i in
                        Capsule()
                            .fill(i == index ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(.white.opacity(0.35)))
                            .frame(width: i == index ? 22 : 7, height: 7)
                    }
                }
                .padding(.bottom, 14)
                .animation(.snappySpring, value: index)
            }
        }
        .frame(height: height)
        .overlay(alignment: .topLeading) {
            HStack(spacing: 8) {
                AppLogo(size: 30)
                Text("JustWatch").font(.system(size: 20, weight: .heavy, design: .rounded))
            }
            .padding(.horizontal)
            .padding(.top, 60)
            .shadow(color: .black.opacity(0.5), radius: 6)
        }
        .onReceive(timer) { _ in
            guard model.featured.count > 1 else { return }
            withAnimation(.smooth(duration: 0.8)) { index = (index + 1) % model.featured.count }
        }
        .fullScreenCover(item: $playing) { PlayerScreen(request: $0) }
    }
}

private struct HeroPage: View {
    let item: MediaItem
    var onPlay: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .overlay(RemoteImage(url: item.backdropURL ?? item.posterURL))
                .clipped()
            LinearGradient(stops: [
                .init(color: .black.opacity(0.45), location: 0),
                .init(color: .clear, location: 0.25),
                .init(color: Theme.background.opacity(0.6), location: 0.6),
                .init(color: Theme.background, location: 1),
            ], startPoint: .top, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 12) {
                if let section = model.section(of: item) {
                    Label(section.title, systemImage: section.icon)
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(section.gradient, in: Capsule())
                }
                Text(item.title)
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .lineLimit(2)
                    .shadow(radius: 8)
                HStack(spacing: 10) {
                    if let year = item.year { Text(year) }
                    if let rating = item.rating { Label(String(format: "%.1f", rating), systemImage: "star.fill") }
                    Text(item.kind == .series ? "Serie" : "Película")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.8))

                HStack(spacing: 12) {
                    if item.kind != .series {
                        Button(action: onPlay) {
                            Label("Ver", systemImage: "play.fill")
                                .font(.headline)
                                .padding(.horizontal, 22).padding(.vertical, 12)
                                .background(.white, in: Capsule())
                                .foregroundStyle(.black)
                        }
                        .buttonStyle(PressableStyle())
                    }
                    NavigationLink(value: item) {
                        Label("Info", systemImage: "info.circle")
                            .font(.headline)
                            .padding(.horizontal, 22).padding(.vertical, 12)
                            .background(.ultraThinMaterial, in: Capsule())
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 44)
        }
    }
}
