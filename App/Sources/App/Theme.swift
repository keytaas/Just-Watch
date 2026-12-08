import SwiftUI
import UIKit

enum Theme {
    static let background = Color(red: 0.043, green: 0.043, blue: 0.071)
    static let surface = Color.white.opacity(0.06)
    static let surfaceStrong = Color.white.opacity(0.1)
    static let accent = Color(red: 1.0, green: 0.37, blue: 0.66)
    static let accent2 = Color(red: 0.49, green: 0.30, blue: 1.0)
    static let gradient = LinearGradient(colors: [accent, accent2], startPoint: .topLeading, endPoint: .bottomTrailing)

    static func configureAppearance() {
        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        tab.backgroundEffect = UIBlurEffect(style: .systemChromeMaterialDark)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

extension Animation {
    static let snappySpring = Animation.spring(response: 0.38, dampingFraction: 0.78)
}
