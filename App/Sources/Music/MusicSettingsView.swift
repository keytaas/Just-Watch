import SwiftUI

struct MusicSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("spatialAudio") private var spatial = true
    @AppStorage("autoplay") private var autoplay = true
    @State private var showLogin = false

    var body: some View {
        NavigationStack {
            Form {
                YTMAccountSection(showLogin: $showLogin)
                Section {
                    LabeledContent("Calidad", value: DataSaver.shared.isOn ? "Ahorro de datos" : "Máxima")
                    Toggle("Audio espacial", isOn: $spatial)
                } header: {
                    Text("Sonido")
                } footer: {
                    Text("La calidad es máxima salvo con el ahorro de datos, que se cambia en Ajustes › Descargas y datos (automático con datos móviles, o a mano). Audio espacial convierte el estéreo en sonido envolvente con AirPods y auriculares compatibles, como en Apple Music. Los cambios se aplican desde la siguiente canción.")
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
