import Foundation
import ScreenHardware

/// This owner is the only code that can access its hardware object. The unchecked
/// conformance is justified by confining every operation to this one serial queue.
final class HardwareSession: @unchecked Sendable {
    private let hardware = DisplayHardware()
    private let queue = DispatchQueue(label: "app.screenscontrol.hardware", qos: .userInitiated)

    func perform(_ action: @escaping @Sendable (DisplayHardware) -> Void) {
        queue.async { action(self.hardware) }
    }

    func sync<T>(_ action: (DisplayHardware) -> T) -> T {
        queue.sync { action(hardware) }
    }
}
