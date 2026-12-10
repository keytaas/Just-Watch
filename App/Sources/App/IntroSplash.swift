import SwiftUI
import AVFoundation

/// Intro corta: mientras carga, iOS enseña la pantalla de Lyra (LaunchScreen.storyboard); al abrir,
/// esta vista sigue desde la misma imagen con destellos, ondas «Pulso», el sonidito cósmico y
/// «Now loading…» con su barra abajo (~1,2 s), y se desliza hacia arriba. Un toque la salta.
/// El sonido respeta el interruptor de silencio y no corta la música de otras apps.
struct IntroSplash: View {
    var onFinish: () -> Void
    @AppStorage("splash.sound") private var soundOn = true
    @State private var go = false
    @State private var progress: CGFloat = 0.15
    @State private var leaving = false
    /// Fuera de la vista para que el sonido termine aunque la intro ya se haya ido.
    private static var player: AVAudioPlayer?

    private let stars: [(CGFloat, CGFloat, CGFloat, Double)] = (0..<36).map { _ in
        (.random(in: 0...1), .random(in: 0...1), .random(in: 6...14), .random(in: 0...0.5))
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                Color("LaunchBackground")
                Image(landscape ? "LyraLandscape" : "LyraPortrait")
                    .resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .scaleEffect(go ? 1.04 : 1)
                    .animation(.easeOut(duration: 1.4), value: go)

                ForEach(stars.indices, id: \.self) { i in
                    let s = stars[i]
                    Image(systemName: "sparkle")
                        .font(.system(size: s.2))
                        .foregroundStyle(.white)
                        .shadow(color: .purple, radius: 4)
                        .position(x: s.0 * geo.size.width, y: s.1 * geo.size.height)
                        .scaleEffect(go ? 1 : 0.1)
                        .opacity(go ? 0.9 : 0)
                        .animation(.easeOut(duration: 0.45).delay(s.3), value: go)
                }

                ForEach(0..<2) { i in
                    Circle()
                        .stroke(LinearGradient(colors: [.pink, .purple], startPoint: .top, endPoint: .bottom), lineWidth: 3)
                        .frame(width: 160, height: 160)
                        .scaleEffect(go ? 4 : 0.6)
                        .opacity(go ? 0 : 0.8)
                        .animation(.easeOut(duration: 1.1).delay(Double(i) * 0.2), value: go)
                }

                // Lyra recortada encima: los destellos y las ondas quedan detrás de ella.
                Image(landscape ? "LyraLandscapeFG" : "LyraPortraitFG")
                    .resizable().scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
                    .scaleEffect(go ? 1.04 : 1)
                    .animation(.easeOut(duration: 1.4), value: go)

                VStack(spacing: 8) {
                    Spacer()
                    Text("Now loading…")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .purple, radius: 6)
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18))
                        Capsule()
                            .fill(.white)
                            .frame(width: 220 * progress)
                            .shadow(color: .white.opacity(0.8), radius: 6)
                    }
                    .frame(width: 220, height: 6)
                }
                .padding(.bottom, geo.safeAreaInsets.bottom + 40)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .shadow(color: .black.opacity(0.6), radius: 20, y: 10)
        // Al terminar, la pantalla de carga se desliza hacia arriba y descubre la app.
        .offset(y: leaving ? -(UIScreen.main.bounds.height + 60) : 0)
        .allowsHitTesting(!leaving)
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .task {
            playSound()
            go = true
            withAnimation(.easeInOut(duration: 1.1)) { progress = 1 }
            try? await Task.sleep(for: .seconds(1.2))
            finish()
        }
    }

    private func playSound() {
        guard soundOn, let url = Bundle.main.url(forResource: "splash", withExtension: "m4a") else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        let p = try? AVAudioPlayer(contentsOf: url)
        p?.volume = 0.6
        p?.play()
        Self.player = p
        // Cuando acaba el sonido (~2,6 s), vuelve el modo normal de reproducción para vídeo y música.
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.8))
            Self.player = nil
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        }
    }

    private func finish() {
        guard !leaving else { return }
        withAnimation(.timingCurve(0.7, 0, 0.2, 1, duration: 0.55)) { leaving = true }
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            onFinish()
        }
    }
}
