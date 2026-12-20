import Foundation

/// Decides when the brightness-key listener runs. macOS shows its "keyboard and
/// mouse" privacy indicator for as long as an event tap exists, so the tap is
/// created only while no screen shows an image, plus a short tail so a gesture
/// whose first press already woke the screens can still finish.
public struct RecoveryKeyListening: Equatable, Sendable {
    /// What the app knows about one connected screen.
    public struct Screen: Equatable, Sendable {
        public var blackedOut: Bool
        public var suspended: Bool
        public var disconnected: Bool
        /// A slider setting too dark to see, pending its automatic reversion.
        public var darkAdjusted: Bool

        public init(blackedOut: Bool = false, suspended: Bool = false, disconnected: Bool = false, darkAdjusted: Bool = false) {
            self.blackedOut = blackedOut
            self.suspended = suspended
            self.disconnected = disconnected
            self.darkAdjusted = darkAdjusted
        }

        public var showsImage: Bool { !(blackedOut || suspended || disconnected || darkAdjusted) }
    }

    public struct Decision: Equatable, Sendable {
        public let listen: Bool
        /// Set while listening only because of the tail: ask again after this long.
        public let recheckAfter: TimeInterval?

        public init(listen: Bool, recheckAfter: TimeInterval? = nil) {
            self.listen = listen
            self.recheckAfter = recheckAfter
        }
    }

    /// Long enough to notice that a screen stayed dark after waking and to
    /// press the key three times; short enough that the indicator goes away.
    public static let tailAfterVisible: TimeInterval = 30

    /// The screens-off mode turns every screen off at once. Otherwise every
    /// known screen must be off through the app. An empty list (start-up, or a
    /// session without screens) is not "off": there is nothing to recover.
    public static func allScreensOff(sleepModeOn: Bool, screens: [Screen]) -> Bool {
        sleepModeOn || (!screens.isEmpty && !screens.contains(where: \.showsImage))
    }

    private var off = false
    private var visibleSince: TimeInterval?

    public init() {}

    /// `now` is a monotonic clock, such as the system uptime. The tail counts
    /// from the call that first sees a screen again: nothing calls this while
    /// the screens stay off, however long that lasts.
    public mutating func update(allScreensOff: Bool, now: TimeInterval) -> Decision {
        guard now.isFinite else {
            // An invalid clock must never keep the listener on with a visible screen.
            off = allScreensOff
            visibleSince = nil
            return Decision(listen: allScreensOff)
        }
        if allScreensOff {
            off = true
            visibleSince = nil
            return Decision(listen: true)
        }
        if off {
            off = false
            visibleSince = now
        }
        guard let visibleSince else { return Decision(listen: false) }
        let elapsed = now - visibleSince
        guard elapsed >= 0, elapsed < Self.tailAfterVisible else {
            self.visibleSince = nil
            return Decision(listen: false)
        }
        return Decision(listen: true, recheckAfter: Self.tailAfterVisible - elapsed)
    }
}
