import Foundation

/// Reconnects a disabled monitor on the first keyboard, trackpad or mouse
/// activity after the user has stopped using the Mac for a while. The click
/// that disabled the monitor therefore never turns it back on.
public struct InputWake: Equatable, Sendable {
    public static let armAfterIdle: TimeInterval = 5
    public static let activeWithin: TimeInterval = 1
    public private(set) var isArmed = false

    public init() {}

    /// `idle` is the time since the last input event of the session. Returns
    /// true once, when activity follows a sufficiently long pause.
    public mutating func observe(idle: TimeInterval) -> Bool {
        guard idle.isFinite, idle >= 0 else { return false }
        if !isArmed {
            if idle >= Self.armAfterIdle { isArmed = true }
            return false
        }
        guard idle < Self.activeWithin else { return false }
        isArmed = false
        return true
    }

    public mutating func reset() { isArmed = false }
}
