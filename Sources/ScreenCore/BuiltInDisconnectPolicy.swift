import Foundation

public enum BuiltInDisconnectPolicy {
    public struct External {
        public let online: Bool
        public let active: Bool
        public let blackedOut: Bool
        public let suspended: Bool
        public var isVisible: Bool { online && active && !blackedOut && !suspended }

        public init(online: Bool, active: Bool, blackedOut: Bool, suspended: Bool) {
            self.online = online
            self.active = active
            self.blackedOut = blackedOut
            self.suspended = suspended
        }
    }

    public static func blockedReason(isBuiltIn: Bool, isAvailable: Bool, externals: [External],
                                     displaysAsleep: Bool, controlsBlocked: Bool,
                                     recoveryPending: Bool, shuttingDown: Bool) -> String? {
        guard isBuiltIn else { return "Sólo se puede desconectar la pantalla integrada." }
        guard isAvailable else { return "La desconexión de la integrada no está disponible en este Mac." }
        guard !shuttingDown else { return "ScreensControl está cerrándose." }
        guard !recoveryPending else { return "Hay una recuperación de la sesión anterior pendiente." }
        guard !controlsBlocked else { return "Los controles están bloqueados temporalmente." }
        guard !displaysAsleep else { return "Despierta las pantallas antes de desconectar la integrada." }
        guard externals.contains(where: \.isVisible) else {
            return "Se necesita un monitor externo conectado, activo y con imagen visible."
        }
        return nil
    }

    /// An external monitor may be disabled while any other real display keeps
    /// showing an image, normally the built-in panel.
    public static func externalBlockedReason(isExternal: Bool, isAvailable: Bool, remaining: [External],
                                             displaysAsleep: Bool, controlsBlocked: Bool,
                                             recoveryPending: Bool, shuttingDown: Bool) -> String? {
        guard isExternal else { return "Esta pantalla no es un monitor externo." }
        guard isAvailable else { return "La desconexión de pantallas no está disponible en este Mac." }
        guard !shuttingDown else { return "ScreensControl está cerrándose." }
        guard !recoveryPending else { return "Hay una recuperación de la sesión anterior pendiente." }
        guard !controlsBlocked else { return "Los controles están bloqueados temporalmente." }
        guard !displaysAsleep else { return "Despierta las pantallas antes de desconectar el monitor." }
        guard remaining.contains(where: \.isVisible) else {
            return "Se necesita otra pantalla conectada, activa y con imagen visible."
        }
        return nil
    }

    public enum Event { case topologyChange, wake, emergency, restore, shutdown, startup }

    public static func requiresReconnect(_ event: Event, hasMarker: Bool, hasOnlineExternal: Bool) -> Bool {
        guard hasMarker else { return false }
        switch event {
        case .topologyChange, .wake: return !hasOnlineExternal
        case .emergency, .restore, .shutdown, .startup: return true
        }
    }
}

/// One confirmation lasts for the lifetime of this app session. An expired
/// trial continues to request reconnection until the controller succeeds.
public struct BuiltInDisconnectTrial {
    private static let duration: TimeInterval = 15
    private let now: () -> TimeInterval
    private var deadline: TimeInterval?
    private var confirmed = false

    public init(now: @escaping () -> TimeInterval) {
        self.now = now
    }

    public init() {
        // ContinuousClock includes time spent asleep and ignores wall-clock changes.
        let start = ContinuousClock.now
        self.init {
            let elapsed = start.duration(to: .now).components
            return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        }
    }

    /// nil outside a trial, zero once automatic reconnection is due.
    public var secondsRemaining: Int? {
        guard let deadline else { return nil }
        let remaining = deadline - now()
        guard remaining.isFinite, remaining > 0 else { return 0 }
        return Int(min(Self.duration, remaining).rounded(.up))
    }

    public mutating func begin() {
        guard !confirmed, deadline == nil else { return }
        deadline = now() + Self.duration
    }

    public mutating func confirm() {
        guard let secondsRemaining, secondsRemaining > 0 else { return }
        confirmed = true
        end()
    }

    public func reconnectIfExpired(_ reconnect: () -> Void) {
        if secondsRemaining == 0 { reconnect() }
    }

    public mutating func end() {
        deadline = nil
    }
}
