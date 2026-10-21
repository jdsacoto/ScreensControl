import Foundation
import ScreenCore

public struct PendingDisplayRecovery: Equatable, Sendable {
    public let displayCount: Int
    public let gammaPending: Bool
    public let hasDisruptiveChanges: Bool
    public let errorMessage: String?
}

enum RecoveryComponent {
    case brightness
    case gamma
    case vcp(UInt8)
}

/// Separates a previous process's unfinished work from this process's original
/// values. Initializing/inspecting this object never writes files or monitors.
final class RecoveryJournalManager {
    private let enabled: Bool
    private let file: RecoveryJournalFile?
    private(set) var previous: RecoveryJournalDocument?
    private(set) var current = RecoveryJournalDocument()
    private(set) var errorMessage: String?

    init(enabled: Bool, file suppliedFile: RecoveryJournalFile? = nil) {
        self.enabled = enabled
        var openedFile: RecoveryJournalFile?
        if enabled {
            do {
                openedFile = try suppliedFile ?? RecoveryJournalFile(url: RecoveryJournalFile.defaultURL())
                previous = try openedFile?.load()
            } catch { errorMessage = error.localizedDescription }
        }
        file = openedFile
    }

    var pending: PendingDisplayRecovery? {
        guard enabled, previous != nil || errorMessage != nil else { return nil }
        return PendingDisplayRecovery(displayCount: previous?.displays.count ?? current.displays.count,
                                      gammaPending: (previous ?? current).displays.contains(where: \.gammaModified),
                                      hasDisruptiveChanges: (previous ?? current).displays.contains(where: \.hasDisruptiveChanges),
                                      errorMessage: errorMessage)
    }

    var canMutate: Bool { !enabled || (previous == nil && errorMessage == nil) }

    func recordBrightness(identity: String, kind: RecoveryBrightnessSnapshot.Kind, value: Double) -> Bool {
        record(identity: identity) { if $0.brightness == nil { $0.brightness = RecoveryBrightnessSnapshot(kind: kind, value: value) } }
    }

    func recordGamma(identity: String) -> Bool {
        record(identity: identity) { $0.gammaModified = true }
    }

    func recordVCP(identity: String, code: UInt8, value: UInt16, maximum: UInt16) -> Bool {
        record(identity: identity) {
            if !$0.vcps.contains(where: { $0.code == code }) {
                $0.vcps.append(RecoveryVCPSnapshot(code: code, value: value, maximum: maximum))
            }
        }
    }

    /// Only acknowledge a component after its monitor operation succeeded. On a
    /// disk failure the old journal and in-memory original remain retryable.
    @discardableResult func finishCurrent(identity: String, component: RecoveryComponent) -> Bool {
        guard enabled else { return true }
        guard let uuid = UUID(uuidString: identity), let index = current.displays.firstIndex(where: { $0.identity == uuid }) else { return true }
        var candidate = current
        Self.remove(component, from: &candidate.displays[index])
        candidate.displays.removeAll(where: \.isEmpty)
        guard persist(candidate) else { return false }
        current = candidate
        return true
    }

    /// An explicit visibility override must never be undone to a dark baseline
    /// later in this process, even if persisting the acknowledgement fails. The
    /// old file remains recoverable, and next-process recovery uses visible floors.
    @discardableResult func finishVisibilityOverride(identity: String, component: RecoveryComponent) -> Bool {
        guard enabled else { return true }
        guard let uuid = UUID(uuidString: identity), let index = current.displays.firstIndex(where: { $0.identity == uuid }) else { return true }
        var candidate = current
        Self.remove(component, from: &candidate.displays[index])
        candidate.displays.removeAll(where: \.isEmpty)
        current = candidate
        return persist(candidate)
    }

    func replacePrevious(_ candidate: RecoveryJournalDocument) -> Bool {
        guard enabled, let previous, candidate.sessionID == previous.sessionID else { return false }
        guard persist(candidate) else { return false }
        self.previous = candidate.displays.isEmpty ? nil : candidate
        return true
    }

    /// The UI must explain the loss of saved originals before calling this. The
    /// newest discarded journal remains in one bounded, private quarantine file.
    func discardPending() -> Bool {
        guard enabled else { return true }
        do {
            guard let file else { throw RecoveryJournalError.invalidLocation }
            try file.quarantine()
            previous = nil
            current = RecoveryJournalDocument()
            errorMessage = nil
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }

    private func record(identity: String, update: (inout RecoveryDisplaySnapshot) -> Void) -> Bool {
        guard enabled else { return true }
        guard canMutate, let uuid = UUID(uuidString: identity), uuid.uuidString == identity else { return false }
        var candidate = current
        let index: Int
        if let found = candidate.displays.firstIndex(where: { $0.identity == uuid }) { index = found }
        else {
            index = candidate.displays.count
            candidate.displays.append(RecoveryDisplaySnapshot(identity: uuid))
        }
        update(&candidate.displays[index])
        guard candidate != current else { return true }
        guard persist(candidate) else { return false }
        current = candidate
        return true
    }

    private func persist(_ candidate: RecoveryJournalDocument) -> Bool {
        do {
            guard let file else { throw RecoveryJournalError.invalidLocation }
            if candidate.displays.isEmpty { try file.remove(sessionID: candidate.sessionID) }
            else { try file.save(candidate) }
            errorMessage = nil
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }

    static func remove(_ component: RecoveryComponent, from snapshot: inout RecoveryDisplaySnapshot) {
        switch component {
        case .brightness: snapshot.brightness = nil
        case .gamma: snapshot.gammaModified = false
        case .vcp(let code): snapshot.vcps.removeAll { $0.code == code }
        }
    }
}
