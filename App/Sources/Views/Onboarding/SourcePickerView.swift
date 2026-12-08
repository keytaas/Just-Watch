import SwiftUI

struct SourcePickerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var selected: SourceKind = .xtream
    @State private var showForm = false
    @State private var shake: SourceKind?

    private let columns = [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Elige cómo quieres traer tu contenido. Puedes agregar varias fuentes y se mezclan en los mismos apartados.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(Array(SourceKind.allCases.enumerated()), id: \.element) { i, kind in
                            Button {
                                if kind.isAvailable {
                                    withAnimation(.snappySpring) { selected = kind }
                                } else {
                                    withAnimation(.default) { shake = kind }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { shake = nil }
                                }
                            } label: {
                                SourceKindCard(kind: kind, selected: selected == kind)
                                    .modifier(ShakeEffect(animatableData: shake == kind ? 1 : 0))
                            }
                            .buttonStyle(PressableStyle(scale: 0.96))
                            .staggered(i)
                        }
                    }
                }
                .padding()
            }
            .background(Theme.background.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Button { showForm = true } label: {
                    Text("Continuar con \(selected.title)")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(Theme.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .foregroundStyle(.white)
                }
                .buttonStyle(PressableStyle())
                .padding()
                .background(.ultraThinMaterial)
            }
            .navigationTitle("Nueva fuente")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cerrar") { dismiss() } }
            }
            .navigationDestination(isPresented: $showForm) {
                SourceFormView(kind: selected) { dismiss() }
            }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }
}

struct SourceKindCard: View {
    let kind: SourceKind
    let selected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top) {
                Image(systemName: kind.icon)
                    .font(.system(size: 28, weight: .semibold))
                    .symbolEffect(.bounce, value: selected)
                Spacer()
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.white, Theme.accent)
                        .transition(.scale.combined(with: .opacity))
                } else if !kind.isAvailable {
                    Text("Pronto")
                        .font(.caption2.bold())
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.white.opacity(0.12), in: Capsule())
                }
            }
            Spacer(minLength: 6)
            Text(kind.title).font(.headline)
            Text(kind.subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(selected ? Theme.accent.opacity(0.12) : Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(selected ? Theme.accent : .white.opacity(0.06), lineWidth: selected ? 2 : 1))
        .opacity(kind.isAvailable ? 1 : 0.5)
        .scaleEffect(selected ? 1.02 : 1)
    }
}

struct ShakeEffect: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(animatableData * .pi * 4), y: 0))
    }
}
