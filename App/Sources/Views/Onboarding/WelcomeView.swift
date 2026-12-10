import SwiftUI

struct WelcomeView: View {
    @State private var showPicker = false
    @State private var appear = false

    var body: some View {
        ZStack {
            AnimatedBackground()
            VStack(spacing: 22) {
                Spacer()
                AppLogo(size: 96)
                    .rotationEffect(.degrees(appear ? 0 : -20))
                    .scaleEffect(appear ? 1 : 0.5)
                VStack(spacing: 10) {
                    Text("Bienvenido a Just-Play")
                        .font(.system(size: 32, weight: .heavy, design: .rounded))
                        .multilineTextAlignment(.center)
                    Text("Anime, H, películas, series y TV en vivo desde tus propias fuentes. Empieza conectando tu servidor Xtream Codes.")
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.75))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 28)
                }
                .opacity(appear ? 1 : 0)
                .offset(y: appear ? 0 : 20)

                HStack(spacing: 10) {
                    ForEach(Array([AppSection.anime, .hentai, .manga, .movies, .live].enumerated()), id: \.element) { i, s in
                        Image(systemName: s.icon)
                            .font(.headline)
                            .frame(width: 44, height: 44)
                            .background(s.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .staggered(i + 4)
                    }
                }
                Spacer()
                Button {
                    showPicker = true
                } label: {
                    Label("Agregar una fuente", systemImage: "plus.circle.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(PressableStyle())
                .padding(.horizontal, 24)
                .padding(.bottom, 30)
                .opacity(appear ? 1 : 0)
            }
        }
        .onAppear { withAnimation(.spring(response: 0.8, dampingFraction: 0.7).delay(1.2)) { appear = true } }
        .sheet(isPresented: $showPicker) { SourcePickerView() }
    }
}
