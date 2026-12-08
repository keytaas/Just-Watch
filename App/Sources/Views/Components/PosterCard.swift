import SwiftUI

struct PosterCard: View {
    let item: MediaItem
    /// Ancho fijo (filas horizontales). `nil` = ocupa la celda (cuadrículas).
    var width: CGFloat? = 130
    var progress: Double? = nil

    private var isLive: Bool { item.kind == .live }
    private var ratio: CGFloat { isLive ? 16 / 10 : 2 / 3 }
    private var cardWidth: CGFloat? { width.map { isLive ? $0 * 1.45 : $0 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            artwork
            Text(item.title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: cardWidth)
    }

    private var artwork: some View {
        Color.clear
            .aspectRatio(ratio, contentMode: .fit)
            .overlay {
                if isLive {
                    ZStack {
                        LinearGradient(colors: [Color.white.opacity(0.1), Color.white.opacity(0.04)], startPoint: .top, endPoint: .bottom)
                        RemoteImage(url: item.posterURL, contentMode: .fit, placeholderIcon: "tv")
                            .padding(14)
                    }
                } else {
                    RemoteImage(url: item.posterURL ?? item.backdropURL)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.08), lineWidth: 1))
            .overlay(alignment: .topTrailing) {
                if let rating = item.rating, !isLive {
                    RatingBadge(rating: rating).padding(6)
                }
            }
            .overlay(alignment: .topLeading) {
                if isLive { LiveBadge().padding(6) }
            }
            .overlay(alignment: .bottom) {
                if let progress, progress > 0 {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.25))
                            Capsule().fill(Theme.gradient).frame(width: geo.size.width * progress)
                        }
                    }
                    .frame(height: 4)
                    .padding(8)
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 10, y: 6)
    }
}

struct RatingBadge: View {
    let rating: Double
    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "star.fill").font(.system(size: 8, weight: .bold))
            Text(String(format: "%.1f", rating)).font(.system(size: 10, weight: .bold, design: .rounded))
        }
        .foregroundStyle(.yellow)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

struct LiveBadge: View {
    @State private var pulse = false
    var body: some View {
        HStack(spacing: 4) {
            Circle().fill(.red).frame(width: 6, height: 6)
                .scaleEffect(pulse ? 1.3 : 0.8)
                .opacity(pulse ? 1 : 0.6)
            Text("EN VIVO").font(.system(size: 9, weight: .heavy, design: .rounded))
        }
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
        .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever()) { pulse = true } }
    }
}

struct PosterSkeleton: View {
    var width: CGFloat = 130
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ShimmerView()
                .frame(width: width, height: width * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            ShimmerView().frame(width: width * 0.7, height: 10).clipShape(Capsule())
        }
    }
}

/// Botón que se "hunde" al tocarlo.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.94
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(.snappySpring, value: configuration.isPressed)
    }
}
