import SwiftUI

struct ExploreView: View {
    @Environment(AppModel.self) private var model
    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(Array(model.visibleSections.enumerated()), id: \.element) { i, section in
                        NavigationLink(value: section) {
                            SectionTile(section: section, count: model.categories(in: section).count,
                                        locked: section.isAdult && model.lockAdult && !model.adultUnlocked)
                        }
                        .buttonStyle(PressableStyle(scale: 0.95))
                        .staggered(i)
                    }
                }
                .padding()
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Explorar")
            .refreshable { await model.refresh(force: true) }
            .appDestinations()
        }
    }
}

struct SectionTile: View {
    let section: AppSection
    let count: Int
    var locked = false
    @State private var glow = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 22, style: .continuous).fill(section.gradient)
            Image(systemName: section.icon)
                .font(.system(size: 90, weight: .bold))
                .foregroundStyle(.white.opacity(0.18))
                .rotationEffect(.degrees(glow ? -8 : 8))
                .offset(x: 70, y: -30)
                .animation(.easeInOut(duration: 3).repeatForever(autoreverses: true), value: glow)
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: locked ? "lock.fill" : section.icon).font(.title2.bold())
                Spacer()
                Text(section.title).font(.title2.weight(.heavy))
                Text(section == .manga ? "MangaDex y +18" : (count == 0 ? (section == .hentai ? "Fuentes privadas" : section == .jav ? "Fuentes privadas" : "Próximamente") : "\(count) categorías"))
                    .font(.caption.weight(.semibold))
                    .opacity(0.8)
            }
            .padding(16)
        }
        .foregroundStyle(.white)
        .frame(height: 170)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: section.colors[0].opacity(0.35), radius: 12, y: 8)
        .onAppear { glow = true }
    }
}
