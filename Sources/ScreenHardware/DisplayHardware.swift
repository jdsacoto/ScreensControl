import Foundation
import CoreGraphics
import ScreenCore

public enum BrightnessBackend: String, Codable, Sendable {
    case apple = "Apple nativo"
    case ddc = "DDC / CI"
    case software = "Software"
}

public struct DisplayProbe: Sendable {
    public let backend: BrightnessBackend
    public let brightness: Double
    public let gamma: Bool
    public let contrast: DDCValue?
    public let volume: DDCValue?
    public let input: DDCValue?
    public let power: DDCValue?
}

public struct EmergencyDisplayTarget: Sendable {
    public let id: UInt32
    public let identity: String
    public let backend: BrightnessBackend
    public init(id: UInt32, identity: String, backend: BrightnessBackend) {
        self.id = id; self.identity = identity; self.backend = backend
    }
}

/// All access must be serialized by the caller, including probe, sync and quit.
public final class DisplayHardware {
    private let native = NativeBrightness()
    private let ddc = DDCController()
    private let gamma = GammaController()
    private let recovery: RecoveryJournalManager
    private let connection: DisplayConnectionController?
    private var identities: [UInt32: String] = [:]
    private var brightnessMaximums: [UInt32: UInt16] = [:]
    private var originalBrightness: [UInt32: (BrightnessBackend, Double)] = [:]
    private var originalVCP: [UInt32: [UInt8: UInt16]] = [:]
    private var originalVCPMaximums: [UInt32: [UInt8: UInt16]] = [:]
    private var suspended: Set<UInt32> = []

    public init(persistenceEnabled: Bool = true, connection: DisplayConnectionController? = nil) {
        self.connection = connection
        recovery = RecoveryJournalManager(enabled: persistenceEnabled)
    }

    /// Inspection is read-only. Previous-session settings are never applied at
    /// launch, during probing, or by the diagnostic command.
    public var pendingRecovery: PendingDisplayRecovery? { recovery.pending }

    public func probe(_ id: UInt32, builtIn: Bool) -> DisplayProbe {
        guard adoptCurrentIdentity(id) else {
            return DisplayProbe(backend: .software, brightness: 1, gamma: false, contrast: nil, volume: nil, input: nil, power: nil)
        }
        let apple = native.read(id)
        let external = !builtIn && ddc.supports(displayID: id)
        let brightness = apple == nil && external ? ddc.read(displayID: id, code: 0x10) : nil
        if let brightness, brightness.maximum > 0 { brightnessMaximums[id] = brightness.maximum }
        let backend: BrightnessBackend = apple != nil ? .apple : (brightness != nil && brightness!.maximum > 0 ? .ddc : .software)
        let level = apple ?? brightness.flatMap { $0.maximum > 0 ? Double($0.current) / Double($0.maximum) : nil } ?? 1
        return DisplayProbe(backend: backend, brightness: min(1, max(0, level)), gamma: gamma.supports(id),
            contrast: external ? ddc.read(displayID: id, code: 0x12) : nil,
            volume: external ? ddc.read(displayID: id, code: 0x62) : nil,
            input: external ? ddc.read(displayID: id, code: 0x60) : nil,
            power: external ? ddc.read(displayID: id, code: 0xD6) : nil)
    }

    public func readBrightness(_ id: UInt32, backend: BrightnessBackend) -> Double? {
        guard validateIdentity(id) else { return nil }
        let value: Double?
        switch backend {
        case .apple: value = native.read(id)
        case .ddc:
            if let vcp = ddc.read(displayID: id, code: 0x10), vcp.maximum > 0 {
                brightnessMaximums[id] = vcp.maximum
                value = Double(vcp.current) / Double(vcp.maximum)
            } else { value = nil }
        case .software: value = nil
        }
        guard validateIdentity(id), let value, value.isFinite else { return nil }
        return min(1, max(0, value))
    }

    public func setBrightness(_ id: UInt32, backend: BrightnessBackend, value: Double) -> Bool {
        guard recovery.canMutate, value.isFinite, backend != .software, validateIdentity(id),
              let identity = identities[id] else { return false }
        if originalBrightness[id] == nil {
            guard let previous = readBrightness(id, backend: backend) else { return false }
            guard recovery.recordBrightness(identity: identity, kind: backend == .apple ? .apple : .ddc, value: previous) else { return false }
            originalBrightness[id] = (backend, previous)
        } else if let (originalBackend, value) = originalBrightness[id] {
            guard recovery.recordBrightness(identity: identity, kind: originalBackend == .apple ? .apple : .ddc, value: value) else { return false }
        }
        return writeBrightness(id, backend: backend, value: value)
    }

    public func setColor(_ id: UInt32, settings: DisplaySettings) -> Bool {
        guard recovery.canMutate, validateIdentity(id) else { return false }
        return gamma.apply(id, settings: settings.normalized()) { recovery.recordGamma(identity: $0) }
    }

    public func setVCP(_ id: UInt32, code: UInt8, value: UInt16) -> Bool {
        guard recovery.canMutate, [UInt8(0x12), 0x62, 0x60, 0xD6].contains(code),
              validateIdentity(id), let identity = identities[id] else { return false }
        // Read before every change: this confirms the capability and its current
        // range even when the monitor switched mode since the original probe.
        guard let previous = ddc.read(displayID: id, code: code), validateIdentity(id) else { return false }
        let target: UInt16
        if [UInt8(0x12), 0x62].contains(code) {
            guard previous.maximum > 0 else { return false }
            target = min(value, previous.maximum)
        } else {
            guard (code == 0x60 && (1...255).contains(value)) || (code == 0xD6 && (1...5).contains(value)) else { return false }
            target = value
        }
        let original = originalVCP[id]?[code] ?? previous.current
        let originalMaximum = originalVCPMaximums[id]?[code] ?? previous.maximum
        guard recovery.recordVCP(identity: identity, code: code, value: original, maximum: originalMaximum) else { return false }
        if originalVCP[id]?[code] == nil {
            originalVCP[id, default: [:]][code] = previous.current
            originalVCPMaximums[id, default: [:]][code] = previous.maximum
        }
        let success = ddc.write(displayID: id, code: code, value: target)
        if success && code == 0xD6 {
            if value == 1 { suspended.remove(id) } else { suspended.insert(id) }
        }
        return success
    }

    public func restore(_ id: UInt32) -> Bool {
        guard !isDisconnected(id, identity: identities[id]) else { return false }
        let hasHardwareSnapshot = originalBrightness[id] != nil || originalVCP[id] != nil || suspended.contains(id)
        if hasHardwareSnapshot && !validateIdentity(id) { return false }
        let identity = identities[id] ?? DisplayIdentity.current(id)
        var success = gamma.restore(id)
        if success, let identity { success = recovery.finishCurrent(identity: identity, component: .gamma) }
        guard hasHardwareSnapshot else { return success }

        // Wake is the unavoidable prerequisite to restoring a suspended monitor.
        // Preserve all pending values if the wake command cannot be sent.
        if suspended.contains(id) {
            guard validateIdentity(id), ddc.write(displayID: id, code: 0xD6, value: 1) else { return false }
            suspended.remove(id)
            if originalVCP[id]?[0xD6] == 1, let identity,
               recovery.finishCurrent(identity: identity, component: .vcp(0xD6)) {
                originalVCP[id]?.removeValue(forKey: 0xD6)
                originalVCPMaximums[id]?.removeValue(forKey: 0xD6)
            }
            Thread.sleep(forTimeInterval: 0.15)
        }

        // Non-disruptive values come first. Remove each snapshot only after
        // success, so a partial failure can be retried without losing originals.
        if let (backend, value) = originalBrightness[id] {
            if writeBrightness(id, backend: backend, value: value), let identity,
               recovery.finishCurrent(identity: identity, component: .brightness) { originalBrightness.removeValue(forKey: id) }
            else { success = false }
        }
        for code: UInt8 in [0x12, 0x62] {
            if let value = originalVCP[id]?[code] {
                if validateIdentity(id), ddc.write(displayID: id, code: code, value: value), let identity,
                   recovery.finishCurrent(identity: identity, component: .vcp(code)) {
                    originalVCP[id]?.removeValue(forKey: code)
                    originalVCPMaximums[id]?.removeValue(forKey: code)
                }
                else { success = false }
            }
        }
        // Do not remove the I/O route while another restoration still needs it.
        guard success else { return false }
        // An "on" state is safe before changing the input; an off/standby state
        // is last because it may stop DDC entirely. Input can also stop DDC,
        // hence failures retain their snapshot and are reported to the caller.
        let originalPower = originalVCP[id]?[0xD6]
        let tail: [UInt8] = originalPower == 1 ? [0xD6, 0x60] : [0x60, 0xD6]
        for code in tail {
            if let value = originalVCP[id]?[code] {
                guard validateIdentity(id), ddc.write(displayID: id, code: code, value: value), let identity,
                      recovery.finishCurrent(identity: identity, component: .vcp(code)) else { return false }
                originalVCP[id]?.removeValue(forKey: code)
                originalVCPMaximums[id]?.removeValue(forKey: code)
            }
        }
        if originalVCP[id]?.isEmpty == true { originalVCP.removeValue(forKey: id) }
        if originalVCPMaximums[id]?.isEmpty == true { originalVCPMaximums.removeValue(forKey: id) }
        return true
    }

    public func restoreAll() -> Bool {
        let ids = Set(originalBrightness.keys).union(originalVCP.keys).union(suspended).union(gamma.modifiedDisplayIDs)
        let online = onlineDisplaysByIdentity()
        let attemptedIdentities = Set(ids.compactMap { id -> String? in
            guard let identity = identities[id], online[identity] == id else { return nil }
            return identity
        })
        var success = true
        for id in ids {
            if let identity = identities[id], online[identity] != id { continue }
            success = restore(id) && success
        }
        // Reconnection can change CGDisplayID. Durable originals stay keyed by
        // UUID instead of being applied to a recycled session handle.
        for snapshot in recovery.current.displays where !attemptedIdentities.contains(snapshot.identity.uuidString) {
            guard let id = online[snapshot.identity.uuidString], adoptCurrentIdentity(id) else { success = false; continue }
            var remaining = snapshot
            let restored = restoreRecordedSnapshot(&remaining, id: id, ensureVisible: false, includeDisruptiveChanges: true)
            for component in completedComponents(original: snapshot, remaining: remaining) {
                if recovery.finishCurrent(identity: snapshot.identity.uuidString, component: component) {
                    clearMemoryComponent(identity: snapshot.identity.uuidString, component: component)
                } else { success = false }
            }
            success = restored && success
        }
        return success
    }

    /// Explicit emergency recovery may override a zero-brightness baseline.
    /// Keep already-bright panels unchanged and never adopt a recycled display ID.
    public func emergencyRecover(_ targets: [EmergencyDisplayTarget]) -> Bool {
        // Native brightness and color are restored before any potentially slow
        // DDC operation. Recovery remains possible when persistence is unavailable.
        let profileRestored = gamma.resetToSystemProfile()
        var success = profileRestored || !targets.isEmpty
        var valid: [EmergencyDisplayTarget] = []
        for target in targets {
            guard DisplayIdentity.current(target.id) == target.identity,
                  adoptCurrentIdentity(target.id) else { success = false; continue }
            let restored = profileRestored || (gamma.hasOriginal(identity: target.identity) && gamma.restore(target.id))
            if restored && gamma.isVisiblyUsable(target.id) {
                _ = recovery.finishVisibilityOverride(identity: target.identity, component: .gamma)
            } else { success = false }
            valid.append(target)
        }
        for target in valid where target.backend == .apple && !suspended.contains(target.id) {
            success = makeTargetVisible(target) && success
        }
        for target in valid where target.backend == .ddc || suspended.contains(target.id) || originalVCP[target.id]?[0xD6] != nil {
            if suspended.contains(target.id) || originalVCP[target.id]?[0xD6] != nil {
                guard ddc.write(displayID: target.id, code: 0xD6, value: 1) else { success = false; continue }
                suspended.remove(target.id)
                _ = recovery.finishVisibilityOverride(identity: target.identity, component: .vcp(0xD6))
                originalVCP[target.id]?.removeValue(forKey: 0xD6)
                originalVCPMaximums[target.id]?.removeValue(forKey: 0xD6)
            }
            if target.backend != .software { success = makeTargetVisible(target) && success }
        }
        return success
    }

    private func makeTargetVisible(_ target: EmergencyDisplayTarget) -> Bool {
        guard let actual = readBrightness(target.id, backend: target.backend),
              writeBrightness(target.id, backend: target.backend, value: max(0.5, actual)) else { return false }
        _ = recovery.finishVisibilityOverride(identity: target.identity, component: .brightness)
        clearMemoryComponent(identity: target.identity, component: .brightness)
        return true
    }

    /// Explicit user action only. Safe recovery does not replay a previous input
    /// selection or an off/standby state. Omitted/failed values remain pending.
    /// A corrupt file still permits visible native brightness and system color,
    /// but remains blocked until the user explicitly discards the saved record.
    public func recoverPending(includeDisruptiveChanges: Bool = false) -> Bool {
        guard recovery.pending != nil else { return true }
        let profileRestored = gamma.resetToSystemProfile()
        let online = onlineDisplaysByIdentity()
        let overrideCurrentBaseline = recovery.previous == nil
        var success = makeNativeDisplaysVisible(online, overrideCurrentBaseline: overrideCurrentBaseline)
        guard var previous = recovery.previous else {
            _ = makeExternalDisplaysVisible(online, overrideCurrentBaseline: true)
            return false
        }
        // Two passes keep all native panels ahead of DDC, including when a slow
        // or disconnected external monitor was recorded first in the journal.
        let indices = previous.displays.indices.sorted {
            previous.displays[$0].brightness?.kind == .apple && previous.displays[$1].brightness?.kind != .apple
        }
        for index in indices {
            let identity = previous.displays[index].identity.uuidString
            guard let id = online[identity], adoptCurrentIdentity(id) else { success = false; continue }
            success = restoreRecordedSnapshot(&previous.displays[index], id: id, ensureVisible: true,
                                              includeDisruptiveChanges: includeDisruptiveChanges,
                                              profileRestored: profileRestored) && success
        }
        previous.displays.removeAll(where: \.isEmpty)
        let persisted = recovery.replacePrevious(previous)
        return persisted && previous.displays.isEmpty && success
    }

    /// Requires a separate, confirmable UI action. No display writes occur.
    public func discardPendingRecovery() -> Bool {
        guard recovery.discardPending() else { return false }
        originalBrightness.removeAll()
        originalVCP.removeAll()
        originalVCPMaximums.removeAll()
        suspended.removeAll()
        gamma.discardAllSnapshots()
        return true
    }

    private func restoreRecordedSnapshot(_ snapshot: inout RecoveryDisplaySnapshot, id: UInt32,
                                         ensureVisible: Bool, includeDisruptiveChanges: Bool,
                                         profileRestored: Bool = false) -> Bool {
        guard DisplayIdentity.current(id) == snapshot.identity.uuidString, validateIdentity(id) else { return false }
        var success = true
        if snapshot.gammaModified {
            let restored: Bool
            if profileRestored {
                restored = true
            } else if gamma.hasOriginal(identity: snapshot.identity.uuidString) {
                restored = gamma.restore(id)
            } else {
                restored = !ensureVisible && gamma.resetToSystemProfile()
            }
            if restored && gamma.isVisiblyUsable(id) { snapshot.gammaModified = false } else { success = false }
        }
        if let brightness = snapshot.brightness, brightness.kind == .apple {
            if writeBrightness(id, backend: .apple, value: ensureVisible ? (RecoveryVisibilityPolicy.brightness(brightness.value) ?? 0.5) : brightness.value) {
                snapshot.brightness = nil
            } else { success = false }
        }
        // Waking is safe and may be necessary before restoring any external
        // controls. An old off/standby original is retained unless explicitly asked.
        if let power = snapshot.vcps.first(where: { $0.code == 0xD6 }) {
            guard DisplayIdentity.current(id) == snapshot.identity.uuidString,
                  ddc.write(displayID: id, code: 0xD6, value: 1) else { return false }
            suspended.remove(id)
            if power.value == 1 { snapshot.vcps.removeAll { $0.code == 0xD6 } }
        }
        if let brightness = snapshot.brightness, brightness.kind == .ddc {
            let readable = readBrightness(id, backend: .ddc) != nil
            if readable && writeBrightness(id, backend: .ddc, value: ensureVisible ? (RecoveryVisibilityPolicy.brightness(brightness.value) ?? 0.5) : brightness.value) {
                snapshot.brightness = nil
            } else { success = false }
        }
        for code: UInt8 in [0x12, 0x62] {
            guard let original = snapshot.vcps.first(where: { $0.code == code }) else { continue }
            guard let current = ddc.read(displayID: id, code: code), current.maximum > 0,
                  DisplayIdentity.current(id) == snapshot.identity.uuidString else { success = false; continue }
            var value = min(original.value, current.maximum)
            if ensureVisible && code == 0x12 { value = RecoveryVisibilityPolicy.contrast(value, currentMaximum: current.maximum) ?? current.maximum }
            if ddc.write(displayID: id, code: code, value: value) { snapshot.vcps.removeAll { $0.code == code } }
            else { success = false }
        }
        if includeDisruptiveChanges && success {
            // Input may remove the I/O route. Standby/off remains last.
            for code: UInt8 in [0x60, 0xD6] {
                guard let original = snapshot.vcps.first(where: { $0.code == code }) else { continue }
                guard DisplayIdentity.current(id) == snapshot.identity.uuidString,
                      ddc.write(displayID: id, code: code, value: original.value) else { return false }
                snapshot.vcps.removeAll { $0.code == code }
            }
        }
        return success && snapshot.isEmpty
    }

    private func makeNativeDisplaysVisible(_ online: [String: UInt32], overrideCurrentBaseline: Bool = false) -> Bool {
        var success = true
        for (identity, id) in online {
            guard let value = native.read(id) else { continue }
            guard DisplayIdentity.current(id) == identity, adoptCurrentIdentity(id) else { success = false; continue }
            if overrideCurrentBaseline {
                success = makeTargetVisible(EmergencyDisplayTarget(id: id, identity: identity, backend: .apple)) && success
            } else if value < 0.5 { success = writeBrightness(id, backend: .apple, value: 0.5) && success }
        }
        return success
    }

    private func makeExternalDisplaysVisible(_ online: [String: UInt32], overrideCurrentBaseline: Bool = false) -> Bool {
        var success = true
        for (identity, id) in online where DisplayKind.current(id) == .external && native.read(id) == nil {
            guard DisplayIdentity.current(id) == identity, adoptCurrentIdentity(id), ddc.supports(displayID: id) else { continue }
            guard let value = readBrightness(id, backend: .ddc) else { success = false; continue }
            if overrideCurrentBaseline {
                success = makeTargetVisible(EmergencyDisplayTarget(id: id, identity: identity, backend: .ddc)) && success
            } else if value < 0.5 { success = writeBrightness(id, backend: .ddc, value: 0.5) && success }
        }
        return success
    }

    /// Reject duplicate UUIDs rather than choosing an arbitrary panel. The map
    /// is reconstructed for each explicit recovery, so hotplug IDs are not replayed.
    private func onlineDisplaysByIdentity() -> [String: UInt32] {
        guard let ids = CoreGraphicsConnectionBackend.readOnlineDisplayIDs() else { return [:] }
        let discovered = ids.compactMap { id -> (UInt32, String)? in
            guard let identity = DisplayIdentity.controllable(id), !isDisconnected(id, identity: identity) else { return nil }
            return (id, identity)
        }
        return Self.uniqueRecoveryRoutes(discovered)
    }

    static func uniqueRecoveryRoutes(_ discovered: [(UInt32, String)]) -> [String: UInt32] {
        var grouped: [String: [UInt32]] = [:]
        for (id, identity) in discovered {
            guard UUID(uuidString: identity)?.uuidString == identity else { continue }
            grouped[identity, default: []].append(id)
        }
        return grouped.reduce(into: [:]) { map, pair in
            if pair.value.count == 1 { map[pair.key] = pair.value[0] }
        }
    }

    private func completedComponents(original: RecoveryDisplaySnapshot, remaining: RecoveryDisplaySnapshot) -> [RecoveryComponent] {
        var components: [RecoveryComponent] = []
        if original.gammaModified && !remaining.gammaModified { components.append(.gamma) }
        if original.brightness != nil && remaining.brightness == nil { components.append(.brightness) }
        for vcp in original.vcps where !remaining.vcps.contains(where: { $0.code == vcp.code }) { components.append(.vcp(vcp.code)) }
        return components
    }

    private func clearMemoryComponent(identity: String, component: RecoveryComponent) {
        for id in identities.keys where identities[id] == identity {
            switch component {
            case .brightness: originalBrightness.removeValue(forKey: id)
            case .gamma: gamma.discardSnapshot(id)
            case .vcp(let code):
                originalVCP[id]?.removeValue(forKey: code)
                originalVCPMaximums[id]?.removeValue(forKey: code)
                if code == 0xD6 { suspended.remove(id) }
            }
        }
    }

    static func rawBrightness(_ value: Double, maximum: UInt16) -> UInt16? {
        guard value.isFinite, maximum > 0 else { return nil }
        return UInt16((min(1, max(0, value)) * Double(maximum)).rounded())
    }

    private func writeBrightness(_ id: UInt32, backend: BrightnessBackend, value: Double) -> Bool {
        guard value.isFinite, validateIdentity(id) else { return false }
        switch backend {
        case .apple:
            let target = min(1, max(0, value))
            guard native.write(id, value: target) else { return false }
            Thread.sleep(forTimeInterval: 0.02)
            guard validateIdentity(id), let actual = native.read(id), actual.isFinite else { return false }
            return abs(actual - target) <= 0.01
        case .ddc:
            guard let maximum = brightnessMaximums[id], let raw = Self.rawBrightness(value, maximum: maximum) else { return false }
            return ddc.write(displayID: id, code: 0x10, value: raw)
        case .software: return false
        }
    }

    // A successful disable can precede the change in CoreGraphics enumeration.
    // The marker also gates queued slider, sync and recovery operations.
    private func isDisconnected(_ id: UInt32, identity: String?) -> Bool {
        guard let record = connection?.record else { return false }
        return id == record.displayID || identity == record.identity.uuidString
    }

    /// Read-only probing may adopt a new panel, after discarding old snapshots.
    private func adoptCurrentIdentity(_ id: UInt32) -> Bool {
        guard let current = DisplayIdentity.controllable(id), !isDisconnected(id, identity: current) else { return false }
        if let previous = identities[id], previous != current { discardSnapshots(id) }
        identities[id] = current
        return true
    }

    /// A changed UUID rejects the in-flight write/restore. Only a later probe or
    /// fresh action can adopt the replacement; an offline snapshot is retained.
    private func validateIdentity(_ id: UInt32) -> Bool {
        let current = DisplayIdentity.controllable(id)
        guard !isDisconnected(id, identity: current) else { return false }
        guard let expected = identities[id] else {
            guard let current else { return false }
            identities[id] = current
            return true
        }
        switch DisplayIdentity.compare(expected: expected, current: current) {
        case .match: return true
        case .offline: return false
        case .replaced: discardSnapshots(id); return false
        }
    }

    private func discardSnapshots(_ id: UInt32) {
        identities.removeValue(forKey: id)
        brightnessMaximums.removeValue(forKey: id)
        originalBrightness.removeValue(forKey: id)
        originalVCP.removeValue(forKey: id)
        originalVCPMaximums.removeValue(forKey: id)
        suspended.remove(id)
        gamma.discardSnapshot(id)
    }
}
