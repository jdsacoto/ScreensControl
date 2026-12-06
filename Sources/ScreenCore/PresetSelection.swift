import Foundation

/// Session-only profile selections, keyed by the display's stable identity.
public struct PresetSelection: Sendable {
    private struct Entry: Sendable {
        let presetID: UUID
        let original: DisplaySettings
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    public func activePreset(for stableID: String) -> UUID? {
        entries[stableID]?.presetID
    }

    public mutating func apply(_ presetID: UUID, to stableID: String, current: DisplaySettings) {
        let original = entries[stableID]?.original ?? current
        entries[stableID] = Entry(presetID: presetID, original: original)
    }

    /// Selecting “Sin perfil” consumes the snapshot from before the first profile.
    public mutating func removePreset(from stableID: String) -> DisplaySettings? {
        entries.removeValue(forKey: stableID)?.original
    }

    /// Manual edits and restorations discard the snapshot without applying it.
    public mutating func clear(for stableID: String) {
        entries.removeValue(forKey: stableID)
    }

    public mutating func clearAll() {
        entries.removeAll()
    }

    public mutating func deletePreset(_ presetID: UUID) {
        entries = entries.filter { $0.value.presetID != presetID }
    }
}
