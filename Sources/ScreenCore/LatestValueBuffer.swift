import Foundation

/// Coalesces a changing control into its latest value while allowing only one
/// outstanding operation. Access this value only from the main thread/actor.
public struct LatestValueBuffer<Value> {
    public private(set) var isInFlight: Bool = false
    private var pending: Value?

    public init() {}

    public var hasPending: Bool { pending != nil }

    /// New edits replace queued edits; an already-started operation is untouched.
    public mutating func offer(_ value: Value) {
        pending = .some(value)
    }

    /// The caller must call `complete()` when the returned operation finishes.
    public mutating func takeNext() -> Value? {
        guard !isInFlight, let value = pending else { return nil }
        pending = nil
        isInFlight = true
        return value
    }

    public mutating func complete() {
        isInFlight = false
    }

    public mutating func cancelPending() {
        pending = nil
    }
}

public enum ControlCadence {
    /// Spaces operation starts, independently of how long the previous operation
    /// took. Invalid clock/interval values or overflow never schedule an infinite
    /// delay; the result is always nonnegative.
    public static func delay(now: TimeInterval, lastStarted: TimeInterval?, minimumInterval: TimeInterval) -> TimeInterval {
        guard let lastStarted,
              now.isFinite, lastStarted.isFinite, minimumInterval.isFinite else { return 0 }
        let nextStart = lastStarted + minimumInterval
        let remaining = nextStart - now
        guard nextStart.isFinite, remaining.isFinite else { return 0 }
        return max(0, remaining)
    }
}
