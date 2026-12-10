import SwiftUI
import AVKit

/// Subtítulos y audio preferidos: se eligen solos al abrir cada vídeo y se recuerda lo último que eligió en el reproductor.
@MainActor
enum TrackPrefs {
    /// Código de idioma ("es", "en", "ja"…), "off" (sin subtítulos) o "" (lo que traiga el vídeo).
    static var subtitle: String {
        get { UserDefaults.standard.string(forKey: "tracks.sub") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "tracks.sub") }
    }
    static var audio: String {
        get { UserDefaults.standard.string(forKey: "tracks.audio") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "tracks.audio") }
    }
    /// Tamaño de los subtítulos en %, 100 = normal.
    static var size: Int {
        get { UserDefaults.standard.object(forKey: "tracks.size") as? Int ?? 100 }
        set { UserDefaults.standard.set(newValue, forKey: "tracks.size") }
    }

    static let languages: [(code: String, name: String)] = [("es", "Español"), ("en", "Inglés"), ("ja", "Japonés"), ("pt", "Portugués"), ("fr", "Francés")]

    private static func lang(_ o: AVMediaSelectionOption) -> String? {
        (o.locale?.language.languageCode?.identifier ?? o.extendedLanguageTag)?.prefix(2).lowercased()
    }

    /// Aplica las preferencias a un vídeo recién cargado.
    static func apply(to item: AVPlayerItem) async {
        if size != 100 {
            item.textStyleRules = AVTextStyleRule(textMarkupAttributes: [kCMTextMarkupAttribute_RelativeFontSize as String: size]).map { [$0] }
        }
        let asset = item.asset
        if !audio.isEmpty, let g = try? await asset.loadMediaSelectionGroup(for: .audible),
           let o = g.options.first(where: { lang($0) == audio }) {
            item.select(o, in: g)
        }
        if !subtitle.isEmpty, let g = try? await asset.loadMediaSelectionGroup(for: .legible) {
            if subtitle == "off" {
                if g.allowsEmptySelection { item.select(nil, in: g) }
            } else if let o = g.options.first(where: { lang($0) == subtitle && !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }) {
                item.select(o, in: g)
            }
        }
    }

    /// Lo que eligió en el menú del reproductor se queda como preferencia.
    static func remember(from item: AVPlayerItem) async {
        let asset = item.asset
        if let g = try? await asset.loadMediaSelectionGroup(for: .audible), g.options.count > 1,
           let o = item.currentMediaSelection.selectedMediaOption(in: g), let l = lang(o) {
            audio = l
        }
        if let g = try? await asset.loadMediaSelectionGroup(for: .legible), !g.options.isEmpty {
            if let o = item.currentMediaSelection.selectedMediaOption(in: g) {
                if let l = lang(o), !o.hasMediaCharacteristic(.containsOnlyForcedSubtitles) { subtitle = l }
            } else {
                subtitle = "off"
            }
        }
    }
}

/// Ajustes › Reproductor.
struct PlayerSettings: View {
    @State private var sub = TrackPrefs.subtitle
    @State private var audio = TrackPrefs.audio
    @State private var size = TrackPrefs.size

    var body: some View {
        Form {
            Section {
                Picker("Subtítulos", selection: $sub) {
                    Text("Los del vídeo").tag("")
                    Text("Sin subtítulos").tag("off")
                    ForEach(TrackPrefs.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                Picker("Audio", selection: $audio) {
                    Text("El del vídeo").tag("")
                    ForEach(TrackPrefs.languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                Picker("Tamaño de subtítulos", selection: $size) {
                    Text("Pequeño").tag(80)
                    Text("Normal").tag(100)
                    Text("Grande").tag(125)
                    Text("Muy grande").tag(150)
                }
            } header: {
                Text("Subtítulos y audio")
            } footer: {
                Text("Se eligen solos en cada vídeo que tenga varias pistas (Jellyfin y servidores con HLS). Si cambia la pista en el reproductor, se recuerda para la próxima vez. Los subtítulos grabados en la imagen no se pueden cambiar.")
            }
        }
        .onChange(of: sub) { _, v in TrackPrefs.subtitle = v }
        .onChange(of: audio) { _, v in TrackPrefs.audio = v }
        .onChange(of: size) { _, v in TrackPrefs.size = v }
        .settingsStyle("Reproductor")
    }
}
