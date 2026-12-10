import SwiftUI

/// Fondo con manchas de color que se mueven despacio.
struct AnimatedBackground: View {
    var colors: [Color] = [Theme.accent, Theme.accent2, Color(red: 0.2, green: 0.5, blue: 1.0)]
    @State private var animate = false
    private let offsets: [CGSize] = [CGSize(width: 130, height: -220), CGSize(width: -150, height: 170), CGSize(width: 110, height: 280)]

    var body: some View {
        ZStack {
            Theme.background
            ForEach(colors.indices, id: \.self) { i in
                let o = offsets[i % offsets.count]
                Circle()
                    .fill(colors[i].opacity(0.45))
                    .frame(width: 340, height: 340)
                    .blur(radius: 100)
                    .offset(x: animate ? o.width : -o.width, y: animate ? o.height : -o.height * 0.6)
            }
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 8).repeatForever(autoreverses: true)) { animate = true }
        }
    }
}

/// Caras de la mascota chibi (Assets: ChibiWink, ChibiSurprised, ChibiCrossed, ChibiSmile).
enum ChibiMood: String {
    case wink = "ChibiWink", surprised = "ChibiSurprised", crossed = "ChibiCrossed", smile = "ChibiSmile"

    /// Mismo criterio que en el PC: error → brazos cruzados, sin resultados → sorpresa, invitación → guiño, vacío → sonrisa.
    static func forTitle(_ title: String) -> ChibiMood {
        let t = title.lowercased()
        if ["no se pudo", "error", "falló"].contains(where: t.contains) { return .crossed }
        if ["sin resultados", "nada por", "no existe", "borrada", "nada sonando"].contains(where: t.contains) { return .surprised }
        if ["conecte", "busca", "busque", "bienvenid"].contains(where: t.contains) { return .wink }
        return .smile
    }
}

/// Mascota chibi pequeña que flota un poco.
struct ChibiView: View {
    var mood: ChibiMood
    var height: CGFloat = 96
    @State private var float = false

    var body: some View {
        Image(mood.rawValue)
            .resizable().scaledToFit()
            .frame(height: height)
            .shadow(color: .purple.opacity(0.35), radius: 10, y: 6)
            .offset(y: float ? -4 : 2)
            .animation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true), value: float)
            .onAppear { float = true }
            .accessibilityHidden(true)
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    var message: String = ""
    var colors: [Color] = [Theme.accent, Theme.accent2]
    var mood: ChibiMood? = nil

    var body: some View {
        VStack(spacing: 14) {
            ChibiView(mood: mood ?? ChibiMood.forTitle(title))
            Text(title).font(.title3.bold())
            if !message.isEmpty {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

/// Aparición escalonada para listas y cuadrículas.
struct StaggeredAppear: ViewModifier {
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 18)
            .onAppear {
                withAnimation(.snappySpring.delay(Double(min(index, 12)) * 0.04)) { shown = true }
            }
    }
}

extension View {
    func staggered(_ index: Int) -> some View { modifier(StaggeredAppear(index: index)) }
}
