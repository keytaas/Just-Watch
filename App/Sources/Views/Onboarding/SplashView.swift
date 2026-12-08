import SwiftUI

struct SplashView: View {
    @State private var appear = false
    @State private var pulse = false

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 18) {
                AppLogo(size: 110)
                    .scaleEffect(appear ? 1 : 0.6)
                    .opacity(appear ? 1 : 0)
                    .shadow(color: Theme.accent.opacity(pulse ? 0.7 : 0.2), radius: pulse ? 40 : 10)
                Text("JustWatch")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.gradient)
                    .opacity(appear ? 1 : 0)
                    .offset(y: appear ? 0 : 14)
            }
        }
        .onAppear {
            withAnimation(.spring(response: 0.6, dampingFraction: 0.65)) { appear = true }
            withAnimation(.easeInOut(duration: 1).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

struct AppLogo: View {
    var size: CGFloat = 80
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Theme.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "play.fill")
                    .font(.system(size: size * 0.4, weight: .black))
                    .foregroundStyle(.white)
                    .offset(x: size * 0.03)
            }
    }
}
