import Foundation

/// Recognizes deliberate external-display disconnect/reconnect cycles from
/// already-filtered topology snapshots. A topology snapshot cannot identify the
/// connector type, so the caller supplies external displays only.
public struct ExternalDisplayRecoverySequence {
    public private(set) var completedCycles: Int = 0
    public private(set) var isArmed: Bool = false

    private let requiredCycles: Int
    private var referenceIDs: Set<String> = []
    private var lastConnectedIDs: Set<String> = []
    private var awaitingReconnect = false
    private var reconnectMinimumCount = 0

    public init(requiredCycles: Int = 2) {
        self.requiredCycles = max(1, requiredCycles)
    }

    /// A built-in display can disappear and return when the app reconfigures
    /// it. Only the external portion of each snapshot may count toward rescue.
    public static func externalIDs<ID>(in onlineIDs: [ID], isBuiltIn: (ID) -> Bool) -> [ID] {
        onlineIDs.filter { !isBuiltIn($0) }
    }

    public mutating func arm(connectedExternalIDs: Set<String>) {
        completedCycles = 0
        isArmed = true
        referenceIDs = connectedExternalIDs
        lastConnectedIDs = connectedExternalIDs
        awaitingReconnect = false
        reconnectMinimumCount = 0
    }

    /// Returns true once, on the reconnect that completes the required cycles.
    /// Repeated notifications with the same snapshot never advance the sequence.
    public mutating func observe(connectedExternalIDs current: Set<String>) -> Bool {
        guard isArmed, current != lastConnectedIDs else { return false }
        let previous = lastConnectedIDs
        lastConnectedIDs = current

        // When armed without any external monitor, initial attachment merely
        // establishes the reference. Only a subsequent detach/attach is a cycle.
        guard !referenceIDs.isEmpty else {
            if !current.isEmpty { referenceIDs = current }
            return false
        }

        if awaitingReconnect {
            // Require an observed increase, not just changed IDs. If several
            // original displays disappeared, their reference count must return.
            guard current.count > previous.count,
                  current.count >= reconnectMinimumCount else { return false }
            completedCycles += 1
            awaitingReconnect = false
            reconnectMinimumCount = 0
            referenceIDs = current
            if completedCycles >= requiredCycles {
                isArmed = false
                return true
            }
            return false
        }

        if current.count < previous.count, !referenceIDs.isSubset(of: current) {
            awaitingReconnect = true
            reconnectMinimumCount = referenceIDs.count
        } else if current.count >= previous.count, !referenceIDs.isSubset(of: current) {
            // An ID replacement with no observed reduction is ambiguous (for
            // example, enumeration churn). Rebase without inventing a cycle.
            referenceIDs = current
        }
        return false
    }

    public mutating func reset() {
        completedCycles = 0
        isArmed = false
        referenceIDs = []
        lastConnectedIDs = []
        awaitingReconnect = false
        reconnectMinimumCount = 0
    }
}
