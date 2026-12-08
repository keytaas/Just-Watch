import SwiftUI

struct MusicSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("audioQuality") private var quality = AudioQualityPreference.best.rawValue
    @AppStorage("spatialAudio") private var spatial = true
    @AppStorage("autoplay") private var autoplay = true
    @State private var showLogin = false

    var body: some View {
        NavigationStack {
            Form {
                YTMAccountSection(showLogin: $showLogin)
                Section {
                    Picker("Calidad de streaming", selection: $quality) {
                        ForEach(AudioQualityPreference.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    Toggle("Audio espacial", isOn: $spatial)
                } header: {
                    Text("Sonido")
                } footer: {
                    Text("«Máxima» elige siempre el stream de mayor bitrate disponible. Audio espacial convierte el estéreo en sonido envolvente con AirPods y auriculares compatibles, como en Apple Music. Los cambios se aplican desde la siguiente canción.")
                }
                Section {
                    Toggle("Reproducción automática", isOn: $autoplay)
                } footer: {
                    Text("Cuando se acaba la cola, sigue con canciones parecidas.")
                }
            }
            .navigationTitle("Ajustes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Listo") { dismiss() } }
        }
        .fullScreenCover(isPresented: $showLogin) { YTMLoginView() }
    }
}
