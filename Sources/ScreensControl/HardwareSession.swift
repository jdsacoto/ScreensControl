import Foundation
import ScreenHardware

/// This owner is the only code that can access its hardware object. The unchecked
/// conformance is justified by confining every operation to this one serial queue.
final class HardwareSession: @unchecked Sendable {
    private let hardware: DisplayHardware
    private let queue = DispatchQueue(label: "app.screenscontrol.hardware", qos: .userInitiated)

    init(persistenceEnabled: Bool = true) {
        hardware = DisplayHardware(persistenceEnabled: persistenceEnabled)
    }

    func perform(_ action: @escaping @Sendable (DisplayHardware) -> Void) {
        queue.async { action(self.hardware) }
    }

}
