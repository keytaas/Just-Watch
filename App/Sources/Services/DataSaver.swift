import Foundation
import CoreGraphics
import Network
import Observation

/// Modo de ahorro de datos. Se enciende solo con datos móviles (o compartiendo internet del móvil) o con
/// «Datos reducidos» de iOS, y siempre si el interruptor de Ajustes está puesto.
/// Con él: vídeo a ~480p, música en calidad baja, manga ligero, portadas más pequeñas y sin precargar la siguiente canción.
@MainActor
@Observable
final class DataSaver {
    static let shared = DataSaver()

    enum Mode: String, CaseIterable, Identifiable {
        case auto, on, off
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: "Automático (con datos móviles)"
            case .on: "Activado siempre"
            case .off: "Desactivado"
            }
        }
    }

    /// Automático (se enciende con datos móviles o «Datos reducidos»), siempre o nunca.
    var mode: Mode = DataSaver.initialMode() {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "dataSaver.mode"); publish() }
    }
    private static func initialMode() -> Mode {
        if let m = UserDefaults.standard.string(forKey: "dataSaver.mode").flatMap(Mode.init) { return m }
        // Antes: «ahorro también en Wi-Fi» o el ahorro solo de manga.
        if UserDefaults.standard.bool(forKey: "dataSaver.always") || UserDefaults.standard.bool(forKey: "manga.dataSaver") { return .on }
        return .auto
    }
    /// Datos móviles o «Datos reducidos» ahora mismo.
    private(set) var costlyNetwork = false
    var isOn: Bool { mode == .on || (mode == .auto && costlyNetwork) }

    /// Para leerlo desde cualquier hilo (resolutor de música, fuentes, cargador de imágenes).
    nonisolated static var active: Bool { UserDefaults.standard.bool(forKey: activeKey) }
    nonisolated private static let activeKey = "dataSaver.active"

    /// Límites del modo (vídeo ~480p).
    nonisolated static let videoPeakBitRate: Double = 1_500_000
    nonisolated static let videoMaxSize = CGSize(width: 854, height: 480)

    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let costly = path.isExpensive || path.isConstrained
            Task { @MainActor in
                DataSaver.shared.costlyNetwork = costly
                DataSaver.shared.publish()
            }
        }
        monitor.start(queue: DispatchQueue(label: "justwatch.datasaver"))
        publish()
    }

    private func publish() {
        UserDefaults.standard.set(isOn, forKey: Self.activeKey)
    }
}
