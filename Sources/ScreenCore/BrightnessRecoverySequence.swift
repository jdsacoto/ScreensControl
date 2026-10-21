import Foundation

/// Recognizes deliberate, distinct brightness-up presses using a monotonic clock.
/// The caller supplies key-up events so holding a key can never satisfy the gesture.
public struct BrightnessRecoverySequence {
    public private(set) var count: Int = 0

    private let requiredPresses: Int
    private let window: TimeInterval
    private var firstPressAt: TimeInterval?
    private var lastEventAt: TimeInterval?
    private var isDown = false

    public init(requiredPresses: Int = 3, window: TimeInterval = 2.0) {
        self.requiredPresses = max(1, requiredPresses)
        // An invalid duration must not accidentally permit an unlimited gesture.
        self.window = window.isFinite && window > 0 ? window : 2.0
    }

    public mutating func keyDown(at time: TimeInterval, isRepeat: Bool = false) -> Bool {
        guard time.isFinite else {
            cancel()
            return false
        }
        if let previous = lastEventAt, time < previous {
            cancel()
            return false
        }
        lastEventAt = time

        guard !isRepeat, !isDown else {
            // A repeat with a missed initial down still means the key is held.
            isDown = true
            return false
        }
        isDown = true

        if let firstPressAt, time - firstPressAt <= window {
            count += 1
        } else {
            firstPressAt = time
            count = 1
        }

        guard count >= requiredPresses else { return false }
        count = 0
        firstPressAt = nil
        // Keep isDown true until a physical up; autorepeat after recovery must
        // not start another sequence or produce another recovery callback.
        return true
    }

    public mutating func keyUp() {
        isDown = false
    }

    public mutating func cancel() {
        count = 0
        firstPressAt = nil
        lastEventAt = nil
        isDown = false
    }
}
