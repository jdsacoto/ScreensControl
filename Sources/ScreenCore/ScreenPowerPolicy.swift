import Foundation

/// Keeps a recovery path when turning off the last visible display.
public enum ScreenPowerPolicy {
    public static let emergencyRecoverySeconds: TimeInterval = 60

    /// Other visible displays let the user turn a screen back on manually.
    /// A missing or invalid visible-display count uses the emergency timeout.
    public static func recoveryTimeout(remainingVisibleDisplays: Int) -> TimeInterval? {
        remainingVisibleDisplays <= 0 ? emergencyRecoverySeconds : nil
    }
}
