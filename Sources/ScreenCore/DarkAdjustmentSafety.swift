import Foundation

/// A conservative visibility estimate, not a panel luminance measurement.
/// Extreme slider settings are previews; intentional blackout/sleep is separate.
public enum DarkAdjustmentSafety {
    public static let previewDuration: TimeInterval = 15
    public static let minimumVisibility = 0.08

    public static func visibility(of settings: DisplaySettings) -> Double {
        let safe = settings.normalized()
        let channels = ColorTransform.channelMultipliers(settings: safe)
        let color = 0.2126 * Double(channels.red) + 0.7152 * Double(channels.green) + 0.0722 * Double(channels.blue)
        return color * safe.brightness
    }

    public static func requiresReversion(_ settings: DisplaySettings) -> Bool {
        visibility(of: settings) < minimumVisibility
    }

    public static func recoverySettings(from previous: DisplaySettings) -> DisplaySettings {
        let safe = previous.normalized()
        guard requiresReversion(safe) else { return safe }
        var fallback = DisplaySettings()
        fallback.brightness = max(0.5, safe.brightness)
        return fallback
    }
}

/// Repeated slider input must not postpone the automatic recovery indefinitely.
public struct DarkAdjustmentPreview: Equatable, Sendable {
    public let original: DisplaySettings
    public let deadline: TimeInterval

    public init(previous: DisplaySettings, startedAt: TimeInterval) {
        original = DarkAdjustmentSafety.recoverySettings(from: previous)
        deadline = (startedAt.isFinite ? startedAt : 0) + DarkAdjustmentSafety.previewDuration
    }

    public func hasExpired(at time: TimeInterval) -> Bool {
        !time.isFinite || time >= deadline
    }
}
