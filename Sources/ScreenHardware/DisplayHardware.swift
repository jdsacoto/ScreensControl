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
    private var identities: [UInt32: String] = [:]
    private var brightnessMaximums: [UInt32: UInt16] = [:]
    private var originalBrightness: [UInt32: (BrightnessBackend, Double)] = [:]
    private var originalVCP: [UInt32: [UInt8: UInt16]] = [:]
    private var suspended: Set<UInt32> = []

    public init() {}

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
        guard value.isFinite, backend != .software, validateIdentity(id) else { return false }
        if originalBrightness[id] == nil {
            guard let previous = readBrightness(id, backend: backend) else { return false }
            originalBrightness[id] = (backend, previous)
        }
        return writeBrightness(id, backend: backend, value: value)
    }

    public func setColor(_ id: UInt32, settings: DisplaySettings) -> Bool {
        guard validateIdentity(id) else { return false }
        return gamma.apply(id, settings: settings.normalized())
    }

    public func setVCP(_ id: UInt32, code: UInt8, value: UInt16) -> Bool {
        guard [UInt8(0x12), 0x62, 0x60, 0xD6].contains(code), validateIdentity(id) else { return false }
        // Read before every change: this confirms the capability and its current
        // range even when the monitor switched mode since the original probe.
        guard let previous = ddc.read(displayID: id, code: code), validateIdentity(id) else { return false }
        let target: UInt16
        if [UInt8(0x12), 0x62].contains(code) {
            guard previous.maximum > 0 else { return false }
            target = min(value, previous.maximum)
        } else { target = value }
        if originalVCP[id]?[code] == nil { originalVCP[id, default: [:]][code] = previous.current }
        let success = ddc.write(displayID: id, code: code, value: target)
        if success && code == 0xD6 {
            if value == 1 { suspended.remove(id) } else { suspended.insert(id) }
        }
        return success
    }

    public func restore(_ id: UInt32) -> Bool {
        let hasHardwareSnapshot = originalBrightness[id] != nil || originalVCP[id] != nil || suspended.contains(id)
        if hasHardwareSnapshot && !validateIdentity(id) { return false }
        var success = gamma.restore(id)
        guard hasHardwareSnapshot else { return success }

        // Wake is the unavoidable prerequisite to restoring a suspended monitor.
        // Preserve all pending values if the wake command cannot be sent.
        if suspended.contains(id) {
            guard validateIdentity(id), ddc.write(displayID: id, code: 0xD6, value: 1) else { return false }
            suspended.remove(id)
            if originalVCP[id]?[0xD6] == 1 { originalVCP[id]?.removeValue(forKey: 0xD6) }
            Thread.sleep(forTimeInterval: 0.15)
        }

        // Non-disruptive values come first. Remove each snapshot only after
        // success, so a partial failure can be retried without losing originals.
        if let (backend, value) = originalBrightness[id] {
            if writeBrightness(id, backend: backend, value: value) { originalBrightness.removeValue(forKey: id) }
            else { success = false }
        }
        for code: UInt8 in [0x12, 0x62] {
            if let value = originalVCP[id]?[code] {
                if validateIdentity(id), ddc.write(displayID: id, code: code, value: value) { originalVCP[id]?.removeValue(forKey: code) }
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
                guard validateIdentity(id), ddc.write(displayID: id, code: code, value: value) else { return false }
                originalVCP[id]?.removeValue(forKey: code)
            }
        }
        if originalVCP[id]?.isEmpty == true { originalVCP.removeValue(forKey: id) }
        return true
    }

    public func restoreAll() -> Bool {
        let ids = Set(originalBrightness.keys).union(originalVCP.keys).union(suspended).union(gamma.modifiedDisplayIDs)
        var success = true
        for id in ids { success = restore(id) && success }
        return success
    }

    /// Explicit emergency recovery may override a zero-brightness baseline.
    /// Keep already-bright panels unchanged and never adopt a recycled display ID.
    public func emergencyRecover(_ targets: [EmergencyDisplayTarget]) -> Bool {
        var success = restoreAll()
        gamma.resetToSystemProfile()
        for target in targets {
            guard DisplayIdentity.current(target.id) == target.identity,
                  adoptCurrentIdentity(target.id) else { success = false; continue }
            guard target.backend != .software else { continue }
            guard let actual = readBrightness(target.id, backend: target.backend) else { success = false; continue }
            if writeBrightness(target.id, backend: target.backend, value: max(0.5, actual)) {
                // Do not put the panel back at zero when the user later exits.
                originalBrightness.removeValue(forKey: target.id)
            } else { success = false }
        }
        return success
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

    /// Read-only probing may adopt a new panel, after discarding old snapshots.
    private func adoptCurrentIdentity(_ id: UInt32) -> Bool {
        guard let current = DisplayIdentity.current(id) else { return false }
        if let previous = identities[id], previous != current { discardSnapshots(id) }
        identities[id] = current
        return true
    }

    /// A changed UUID rejects the in-flight write/restore. Only a later probe or
    /// fresh action can adopt the replacement; an offline snapshot is retained.
    private func validateIdentity(_ id: UInt32) -> Bool {
        let current = DisplayIdentity.current(id)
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
        suspended.remove(id)
        gamma.discardSnapshot(id)
    }
}
