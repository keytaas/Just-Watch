import SwiftUI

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
