import Foundation

/// The journal contains display settings only. There are no paths, key events,
/// monitor names, gamma tables, commands or arbitrary VCP codes in its schema.
public struct RecoveryJournalDocument: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public static let maximumBytes = 65_536
    public static let maximumDisplays = 64
    public var version: Int
    public var sessionID: UUID
    public var displays: [RecoveryDisplaySnapshot]

    public init(sessionID: UUID = UUID(), displays: [RecoveryDisplaySnapshot] = []) {
        version = Self.currentVersion
        self.sessionID = sessionID
        self.displays = displays
    }

    public func validated() throws -> RecoveryJournalDocument {
        guard version == Self.currentVersion,
              displays.count <= Self.maximumDisplays,
              Set(displays.map(\.identity)).count == displays.count else { throw RecoveryJournalError.invalidDocument }
        for display in displays {
            guard !display.isEmpty, display.vcps.count <= 4,
                  Set(display.vcps.map(\.code)).count == display.vcps.count else { throw RecoveryJournalError.invalidDocument }
            if let brightness = display.brightness {
                guard brightness.value.isFinite, (0...1).contains(brightness.value) else { throw RecoveryJournalError.invalidDocument }
            }
            for vcp in display.vcps {
                switch vcp.code {
                case 0x12, 0x62:
                    guard vcp.maximum > 0, vcp.value <= vcp.maximum else { throw RecoveryJournalError.invalidDocument }
                case 0x60:
                    guard (1...255).contains(vcp.value) else { throw RecoveryJournalError.invalidDocument }
                case 0xD6:
                    guard (1...5).contains(vcp.value) else { throw RecoveryJournalError.invalidDocument }
                default: throw RecoveryJournalError.invalidDocument
                }
            }
        }
        return self
    }

    public static func decode(_ data: Data) throws -> RecoveryJournalDocument {
        guard !data.isEmpty, data.count <= maximumBytes,
              let top = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              hasKeys(top, required: ["version", "sessionID", "displays"]),
              isCanonicalUUID(top["sessionID"]), let displays = top["displays"] as? [[String: Any]],
              displays.count <= maximumDisplays else { throw RecoveryJournalError.invalidDocument }
        for display in displays {
            guard hasKeys(display, required: ["identity", "vcps", "gammaModified"], optional: ["brightness"]),
                  isCanonicalUUID(display["identity"]), let vcps = display["vcps"] as? [[String: Any]], vcps.count <= 4 else {
                throw RecoveryJournalError.invalidDocument
            }
            if let brightness = display["brightness"] {
                guard let fields = brightness as? [String: Any], hasKeys(fields, required: ["kind", "value"]) else {
                    throw RecoveryJournalError.invalidDocument
                }
            }
            for vcp in vcps where !hasKeys(vcp, required: ["code", "value", "maximum"]) {
                _ = vcp
                throw RecoveryJournalError.invalidDocument
            }
        }
        return try JSONDecoder().decode(Self.self, from: data).validated()
    }

    public func encoded() throws -> Data {
        let checked = try validated()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(checked)
        guard data.count <= Self.maximumBytes else { throw RecoveryJournalError.invalidDocument }
        return data
    }

    private static func hasKeys(_ fields: [String: Any], required: Set<String>, optional: Set<String> = []) -> Bool {
        required.isSubset(of: Set(fields.keys)) && Set(fields.keys).isSubset(of: required.union(optional))
    }

    private static func isCanonicalUUID(_ field: Any?) -> Bool {
        guard let text = field as? String, let uuid = UUID(uuidString: text) else { return false }
        return text == uuid.uuidString
    }
}

public struct RecoveryDisplaySnapshot: Codable, Equatable, Sendable {
    public var identity: UUID
    public var brightness: RecoveryBrightnessSnapshot?
    public var vcps: [RecoveryVCPSnapshot]
    /// A marker only: a previous process's possibly black gamma is never replayed.
    public var gammaModified: Bool

    public init(identity: UUID, brightness: RecoveryBrightnessSnapshot? = nil,
                vcps: [RecoveryVCPSnapshot] = [], gammaModified: Bool = false) {
        self.identity = identity
        self.brightness = brightness
        self.vcps = vcps
        self.gammaModified = gammaModified
    }

    public var isEmpty: Bool { brightness == nil && vcps.isEmpty && !gammaModified }
    public var hasDisruptiveChanges: Bool { vcps.contains { $0.code == 0x60 || ($0.code == 0xD6 && $0.value != 1) } }
}

public struct RecoveryBrightnessSnapshot: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case apple, ddc }
    public var kind: Kind
    public var value: Double
    public init(kind: Kind, value: Double) { self.kind = kind; self.value = value }
}

public struct RecoveryVCPSnapshot: Codable, Equatable, Sendable {
    public var code: UInt8
    public var value: UInt16
    public var maximum: UInt16
    public init(code: UInt8, value: UInt16, maximum: UInt16) {
        self.code = code; self.value = value; self.maximum = maximum
    }
}

public enum RecoveryJournalError: LocalizedError {
    case invalidDocument
    case invalidLocation
    case unsafeFile
    case differentSession
    case ioFailure

    public var errorDescription: String? {
        switch self {
        case .invalidDocument: return "La recuperación guardada tiene un formato, versión o valor no válido."
        case .invalidLocation: return "La ubicación de recuperación no es un archivo local privado válido."
        case .unsafeFile: return "El archivo de recuperación no es un archivo privado seguro del usuario actual."
        case .differentSession: return "El archivo de recuperación pertenece a otra sesión; no se sobrescribió."
        case .ioFailure: return "No se pudo guardar de forma segura la recuperación. Los nuevos cambios se han bloqueado."
        }
    }
}

/// A saved zero baseline must not undo an explicit rescue after a crash.
public enum RecoveryVisibilityPolicy {
    public static func brightness(_ original: Double) -> Double? {
        guard original.isFinite, (0...1).contains(original) else { return nil }
        return max(0.5, original)
    }

    public static func contrast(_ original: UInt16, currentMaximum: UInt16) -> UInt16? {
        guard currentMaximum > 0 else { return nil }
        return max(min(original, currentMaximum), UInt16(ceil(Double(currentMaximum) * 0.1)))
    }
}
