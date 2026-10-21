import Combine
import Foundation
import ServiceManagement

/// Controls only the main app's native login item; it never installs a helper.
/// Registration is opt-in through setEnabled, not a side effect of initialization.
@MainActor final class LoginItemController: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var requiresApproval = false
    @Published private(set) var busy = false
    @Published private(set) var error: String?
    let demo: Bool

    private let service = SMAppService.mainApp
    private var mutationError: String?

    init(demo: Bool) {
        self.demo = demo
        refresh()
    }

    /// Reads the system's state rather than a preference that could become stale.
    func refresh() {
        guard !demo else {
            enabled = false
            requiresApproval = false
            error = nil
            return
        }
        let status = service.status
        enabled = status == .enabled
        requiresApproval = status == .requiresApproval
        error = mutationError
        if status == .notFound && error == nil {
            error = "macOS no encuentra esta copia de la app para el inicio de sesión. Abre la app instalada y vuelve a intentarlo."
        }
    }

    func setEnabled(_ requested: Bool) {
        guard !demo, !busy else { return }
        mutationError = nil
        refresh()
        if requested {
            // A registered item awaiting approval is not enabled. Approval is a
            // separate, explicit action in System Settings, not another register.
            guard !enabled, !requiresApproval else { return }
            busy = true
            do {
                try service.register()
            } catch {
                let status = service.status
                if status != .enabled && status != .requiresApproval {
                    mutationError = "No se pudo activar el inicio de sesión: \(error.localizedDescription)"
                }
            }
            busy = false
            refresh()
        } else {
            guard enabled || requiresApproval else { return }
            busy = true
            // The completion variant prevents a second registration until the
            // system has finished removing the previous item.
            service.unregister { [weak self] operationError in
                Task { @MainActor in
                    guard let self else { return }
                    if let operationError, self.service.status != .notRegistered {
                        self.mutationError = "No se pudo desactivar el inicio de sesión: \(operationError.localizedDescription)"
                    }
                    self.busy = false
                    self.refresh()
                }
            }
        }
    }

    func openSettings() {
        guard !demo else { return }
        SMAppService.openSystemSettingsLoginItems()
    }
}
