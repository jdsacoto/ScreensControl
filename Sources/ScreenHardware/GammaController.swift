import CoreGraphics
import ScreenCore

/// Keeps the exact table read before the first edit, so edits never accumulate.
/// Access only from the hardware serial queue.
public final class GammaController {
    private struct Table {
        let identity: String
        var red: [CGGammaValue]
        var green: [CGGammaValue]
        var blue: [CGGammaValue]
    }
    private var originals: [UInt32: Table] = [:]
    private var modified: Set<UInt32> = []
    private let onlineKinds: () -> [DisplayKind]?
    private let restoreColorSync: () -> Void
    public var modifiedDisplayIDs: Set<UInt32> { modified }
    public convenience init() {
        self.init(onlineKinds: { CoreGraphicsConnectionBackend.readOnlineDisplayIDs()?.map(DisplayKind.current) },
                  restoreColorSync: CGDisplayRestoreColorSyncSettings)
    }

    init(onlineKinds: @escaping () -> [DisplayKind]?, restoreColorSync: @escaping () -> Void) {
        self.onlineKinds = onlineKinds
        self.restoreColorSync = restoreColorSync
    }

    private func capture(_ id: UInt32) -> Table? {
        guard let identity = DisplayIdentity.controllable(id) else { return nil }
        let capacity = CGDisplayGammaTableCapacity(id)
        guard capacity > 1, capacity <= 65_536 else { return nil }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red
        var blue = red
        var count: UInt32 = 0
        guard CGGetDisplayTransferByTable(id, capacity, &red, &green, &blue, &count) == .success,
              count > 1, count <= capacity, DisplayIdentity.current(id) == identity else { return nil }
        red = Array(red.prefix(Int(count))); green = Array(green.prefix(Int(count))); blue = Array(blue.prefix(Int(count)))
        guard red.allSatisfy(\.isFinite), green.allSatisfy(\.isFinite), blue.allSatisfy(\.isFinite) else { return nil }
        return Table(identity: identity, red: red, green: green, blue: blue)
    }

    public func supports(_ id: UInt32) -> Bool { capture(id) != nil }

    func hasOriginal(identity: String) -> Bool { originals.contains { $0.value.identity == identity && modified.contains($0.key) } }

    /// Persist the recovery marker after capturing the original and before any
    /// gamma write. Failure leaves the display unchanged.
    public func apply(_ id: UInt32, settings: DisplaySettings, beforeMutation: (String) -> Bool) -> Bool {
        guard let currentIdentity = DisplayIdentity.controllable(id) else { return false }
        if let original = originals[id], original.identity != currentIdentity {
            discardSnapshot(id)
            return false
        }
        if originals[id] == nil { originals[id] = capture(id) }
        guard let table = originals[id], table.identity == currentIdentity else { return false }
        let channels = ColorTransform.channelMultipliers(settings: settings.normalized())
        guard channels.red.isFinite, channels.green.isFinite, channels.blue.isFinite else { return false }
        var red = table.red.map { min(1, max(0, $0 * channels.red)) }
        var green = table.green.map { min(1, max(0, $0 * channels.green)) }
        var blue = table.blue.map { min(1, max(0, $0 * channels.blue)) }
        guard DisplayIdentity.current(id) == table.identity, beforeMutation(table.identity),
              DisplayIdentity.controllable(id) == table.identity else { return false }
        let result = CGSetDisplayTransferByTable(id, UInt32(red.count), &red, &green, &blue)
        if result == .success { modified.insert(id) }
        return result == .success
    }

    @discardableResult public func restore(_ id: UInt32) -> Bool {
        guard let identity = DisplayIdentity.controllable(id) else { return originals[id] == nil }
        // A display can reconnect under a different CGDisplayID in this session.
        guard let sourceID = originals.first(where: { $0.value.identity == identity && modified.contains($0.key) })?.key else {
            return originals[id] == nil
        }
        guard var table = originals[sourceID] else { return false }
        // A pre-existing fully dark table is not a safe restoration target.
        let safe = Self.isSafeOriginal(red: table.red, green: table.green, blue: table.blue)
        guard DisplayIdentity.controllable(id) == table.identity else { return false }
        guard safe else {
            return resetToSystemProfile() && isVisiblyUsable(id)
        }
        let result = CGSetDisplayTransferByTable(id, UInt32(table.red.count), &table.red, &table.green, &table.blue)
        if result == .success { discardSnapshot(sourceID) }
        return result == .success
    }

    @discardableResult public func restoreAll() -> Bool {
        var success = true
        for id in Array(modified) { success = restore(id) && success }
        return success
    }

    /// Emergency-only reset: recover a usable calibrated system color pipeline
    /// even if a previous app/session left a fully black gamma table behind.
    @discardableResult public func resetToSystemProfile() -> Bool {
        // ColorSync resets every display. With a placeholder present, keep
        // the original tables for individual restoration on identified panels.
        guard let kinds = onlineKinds(), !kinds.isEmpty, !kinds.contains(.placeholder) else { return false }
        restoreColorSync()
        discardAllSnapshots()
        return true
    }

    func isVisiblyUsable(_ id: UInt32) -> Bool {
        guard let table = capture(id) else { return false }
        return Self.isSafeOriginal(red: table.red, green: table.green, blue: table.blue)
    }

    static func isSafeOriginal(red: [Float], green: [Float], blue: [Float]) -> Bool {
        guard red.count > 1, red.count == green.count, red.count == blue.count else { return false }
        return [red, green, blue].allSatisfy { channel in
            channel.allSatisfy { $0.isFinite && (0...1).contains($0) } && (channel.max() ?? 0) >= 0.1
        }
    }

    /// Forgetting recovery is a separate explicit user action and performs no I/O.
    func discardAllSnapshots() {
        originals.removeAll()
        modified.removeAll()
    }

    /// A recycled CGDisplayID must never receive the previous panel's gamma table.
    func discardSnapshot(_ id: UInt32) {
        modified.remove(id)
        originals.removeValue(forKey: id)
    }
}
