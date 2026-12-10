import SwiftUI
import AVFoundation

/// Intro corta: mientras carga se ve la mascota fija (pantalla de arranque de iOS); al abrir,
/// esta vista sigue desde la misma imagen con ondas «Pulso», estrellas y un sonidito cósmico (~1,3 s).
/// Se toca para saltarla. El sonido respeta el interruptor de silencio y no corta la música de otras apps.
struct IntroSplash: View {
    var onFinish: () -> Void
    @AppStorage("splash.sound") private var soundOn = true
    @State private var go = false
    @State private var leaving = false
    @State private var player: AVAudioPlayer?

    /// Mismo tamaño que la imagen de arranque (720 px a 3x = 240 pt) para que no haya salto.
    private let side: CGFloat = 240
    private let stars: [(CGFloat, CGFloat, CGFloat, Double)] = (0..<45).map { _ in
        (.random(in: 0...1), .random(in: 0...1), .random(in: 1...3), .random(in: 0...0.5))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color("LaunchBackground").ignoresSafeArea()

                ForEach(stars.indices, id: \.self) { i in
                    let s = stars[i]
                    Image(systemName: "sparkle")
                        .font(.system(size: s.2 * 3))
                        .foregroundStyle(.white)
                        .position(x: s.0 * geo.size.width, y: s.1 * geo.size.height)
                        .scaleEffect(go ? 1 : 0.2)
                        .opacity(go ? 0.9 : 0)
                        .animation(.easeOut(duration: 0.5).delay(s.3), value: go)
                }

                ForEach(0..<3) { i in
                    Circle()
                        .stroke(LinearGradient(colors: [.pink, .purple], startPoint: .top, endPoint: .bottom), lineWidth: 3)
                        .frame(width: side, height: side)
                        .scaleEffect(go ? 2.2 : 1)
                        .opacity(go ? 0 : 0.9)
                        .animation(.easeOut(duration: 1.0).delay(Double(i) * 0.18), value: go)
                }

                Image("LaunchMascot")
                    .resizable().scaledToFit()
                    .frame(width: side, height: side)
                    .shadow(color: .purple.opacity(go ? 0.9 : 0), radius: 28)
                    .scaleEffect(go ? 1.06 : 1)
                    .animation(.spring(response: 0.35, dampingFraction: 0.45), value: go)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .opacity(leaving ? 0 : 1)
        .allowsHitTesting(!leaving)
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .task {
            playSound()
            go = true
            try? await Task.sleep(for: .seconds(1.1))
            finish()
        }
    }

    private func playSound() {
        guard soundOn, let url = Bundle.main.url(forResource: "splash", withExtension: "m4a") else { return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient)
        player = try? AVAudioPlayer(contentsOf: url)
        player?.volume = 0.6
        player?.play()
    }

    private func finish() {
        guard !leaving else { return }
        withAnimation(.easeIn(duration: 0.3)) { leaving = true }
        Task {
            try? await Task.sleep(for: .seconds(0.6))
            // Vuelve al modo normal de reproducción para vídeo y música (tras acabar el sonidito).
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            onFinish()
        }
    }
}
