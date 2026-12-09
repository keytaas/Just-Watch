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

    /// Interruptor de Ajustes: ahorro también en Wi-Fi.
    var always: Bool = UserDefaults.standard.bool(forKey: "dataSaver.always") {
        didSet { UserDefaults.standard.set(always, forKey: "dataSaver.always"); publish() }
    }
    /// Datos móviles o «Datos reducidos» ahora mismo.
    private(set) var costlyNetwork = false
    var isOn: Bool { always || costlyNetwork }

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
