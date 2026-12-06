import CoreGraphics
import Darwin
import Foundation
import ScreenCore

public protocol DisplayConnectionBackend {
    var isAvailable: Bool { get }
    func onlineDisplayIDs() -> [UInt32]?
    func isBuiltin(_ id: UInt32) -> Bool
    func vendor(_ id: UInt32) -> UInt32
    func isActive(_ id: UInt32) -> Bool
    func identity(_ id: UInt32) -> UUID?
    func setEnabled(displayID: UInt32, enabled: Bool) -> Bool
}

public extension DisplayConnectionBackend {
    func kind(_ id: UInt32) -> DisplayKind {
        DisplayKind(isBuiltIn: isBuiltin(id), vendor: vendor(id))
    }
}

public extension DisplayKind {
    static func current(_ id: UInt32) -> Self {
        Self(isBuiltIn: CGDisplayIsBuiltin(id) != 0, vendor: CGDisplayVendorNumber(id))
    }
}

public final class CoreGraphicsConnectionBackend: DisplayConnectionBackend {
    private typealias Configure = @convention(c) (CGDisplayConfigRef, CGDirectDisplayID, Bool) -> CGError
    private let handle: UnsafeMutableRawPointer?
    private let configure: Configure?

    public init() {
        for (path, name) in [
            ("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", "CGSConfigureDisplayEnabled"),
            ("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", "SLSConfigureDisplayEnabled")
        ] {
            guard let library = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { continue }
            if let symbol = dlsym(library, name) {
                handle = library
                configure = unsafeBitCast(symbol, to: Configure.self)
                return
            }
            dlclose(library)
        }
        handle = nil
        configure = nil
    }

    deinit { if let handle { dlclose(handle) } }

    public var isAvailable: Bool { configure != nil }

    public func onlineDisplayIDs() -> [UInt32]? { Self.readOnlineDisplayIDs() }

    public static func readOnlineDisplayIDs() -> [UInt32]? {
        var ids = [UInt32](repeating: 0, count: 128)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success, Int(count) < ids.count else { return nil }
        return Array(ids.prefix(Int(count)))
    }

    public func isBuiltin(_ id: UInt32) -> Bool { CGDisplayIsBuiltin(id) != 0 }
    public func vendor(_ id: UInt32) -> UInt32 { CGDisplayVendorNumber(id) }
    public func isActive(_ id: UInt32) -> Bool { CGDisplayIsActive(id) != 0 && CGDisplayIsAsleep(id) == 0 }
    public func identity(_ id: UInt32) -> UUID? { DisplayIdentity.current(id).flatMap(UUID.init(uuidString:)) }

    public func setEnabled(displayID: UInt32, enabled: Bool) -> Bool {
        guard displayID != 0, let configure else { return false }
        // Check the actual handle again in case the topology changed since the
        // controller resolved identity. Only enable may target an offline ID.
        if CGDisplayIsOnline(displayID) != 0 {
            guard isBuiltin(displayID) else { return false }
        } else if !enabled { return false }
        var transaction: CGDisplayConfigRef?
        let began = CGBeginDisplayConfiguration(&transaction)
        guard let transaction else { return false }
        guard began == .success, configure(transaction, displayID, enabled) == .success else {
            CGCancelDisplayConfiguration(transaction)
            return false
        }
        // CGDisplayConfiguration.h: Complete consumes the reference on return,
        // including failure. Cancelling it afterwards would use an invalid ref.
        return CGCompleteDisplayConfiguration(transaction, .forSession) == .success
    }
}

public struct BuiltInDisconnectRecord: Equatable, Sendable {
    public let displayID: UInt32
    public let identity: UUID

    var data: Data { Data("1\n\(displayID)\n\(identity.uuidString)\n".utf8) }

    static func decode(_ data: Data) throws -> Self {
        let parts = String(decoding: data, as: UTF8.self).split(separator: "\n")
        guard parts.count == 3, parts[0] == "1", let id = UInt32(parts[1]), id != 0,
              let uuid = UUID(uuidString: String(parts[2])) else { throw RecoveryJournalError.invalidDocument }
        let record = Self(displayID: id, identity: uuid)
        guard record.data == data else { throw RecoveryJournalError.invalidDocument }
        return record
    }
}

/// Separate directory and lock so a display transaction cannot block the color journal.
final class BuiltInDisconnectFile {
    private let file: RecoveryJournalFile

    init(url: URL) throws { file = try RecoveryJournalFile(url: url, maximumBytes: 64) }

    convenience init() throws {
        let parent = try RecoveryJournalFile.defaultURL().deletingLastPathComponent()
        try self.init(url: parent.appendingPathComponent("connection", isDirectory: true)
            .appendingPathComponent("built-in-v1", isDirectory: false))
    }

    func load() throws -> BuiltInDisconnectRecord? { try file.loadData().map(BuiltInDisconnectRecord.decode) }

    func create(_ record: BuiltInDisconnectRecord, then apply: () throws -> Void) throws {
        try file.saveData(record.data, checking: { existing in
            guard existing == nil else { throw RecoveryJournalError.differentSession }
        }, afterCommit: apply)
    }

    /// Keep the enable transaction and its acknowledgement under the same lock
    /// as creation, including when an old guard overlaps an app restart.
    func remove(_ record: BuiltInDisconnectRecord, afterEnabling restore: () throws -> Void) throws {
        try file.removeData(ifMissing: restore) { data in
            guard try BuiltInDisconnectRecord.decode(data) == record else { throw RecoveryJournalError.differentSession }
            try restore()
        }
    }
}

protocol ConnectionGuard: AnyObject {
    var isRunning: Bool { get }
    func start(displayID: UInt32, identity: UUID) -> Bool
    func stop()
}

extension DisplayGuardProcess: ConnectionGuard {}

/// The caller serializes transitions. Initialization inspects the marker only.
public final class DisplayConnectionController {
    public static let demoBuiltInIdentity = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    private let backend: DisplayConnectionBackend
    private let file: BuiltInDisconnectFile?
    private let watchdog: ConnectionGuard?
    private var guardArmed = false
    public private(set) var record: BuiltInDisconnectRecord?
    public private(set) var errorMessage: String?
    public private(set) var markerReadError: String?

    public static func makeDemoBackend() -> DisplayConnectionBackend { DemoConnectionBackend() }

    public convenience init(demo: Bool = false) {
        if demo {
            self.init(backend: Self.makeDemoBackend(), file: nil, watchdog: nil)
        } else {
            let backend = CoreGraphicsConnectionBackend()
            let watchdog = DisplayGuardProcess()
            do {
                let file = try BuiltInDisconnectFile()
                self.init(backend: backend, file: file, watchdog: watchdog)
            } catch {
                self.init(backend: backend, file: nil, watchdog: watchdog)
                markerReadError = error.localizedDescription
                errorMessage = markerReadError
            }
        }
    }

    init(backend: DisplayConnectionBackend, file: BuiltInDisconnectFile?, watchdog: ConnectionGuard?) {
        self.backend = backend
        self.file = file
        self.watchdog = watchdog
        loadRecord()
    }

    public var isAvailable: Bool { backend.isAvailable }
    public var needsGuardRecovery: Bool { record != nil && guardArmed && watchdog?.isRunning == false }

    public func disconnect(displayID: UInt32, identity: UUID, eligibleExternalIDs: Set<UInt32>,
                           stillRequested: () -> Bool = { true }) -> Bool {
        guard markerReadError == nil, record == nil, backend.isAvailable else { return false }
        let target = BuiltInDisconnectRecord(displayID: displayID, identity: identity)
        guard canDisconnect(target, eligibleExternalIDs) else {
            errorMessage = "Se necesita la integrada identificada y un monitor externo activo y visible."
            return false
        }
        if let watchdog {
            guard watchdog.start(displayID: displayID, identity: identity) else {
                errorMessage = "No se pudo iniciar el guardián de la pantalla integrada."
                return false
            }
            guardArmed = true
        }
        do {
            func apply() throws {
                // The external, request or guard may have gone away during launch or fsync.
                guard canDisconnect(target, eligibleExternalIDs), watchdog?.isRunning != false, stillRequested(),
                      backend.setEnabled(displayID: displayID, enabled: false) else {
                    throw ConnectionError.couldNotDisconnect
                }
            }
            if let file { try file.create(target, then: apply) } else { try apply() }
            record = target
            errorMessage = nil
            if needsGuardRecovery {
                if reconnect() { errorMessage = "La integrada se reconectó al detenerse su guardián." }
                return false
            }
            return true
        } catch {
            stopGuard()
            // A durability failure after rename can leave a valid marker. Never
            // erase an unknown or unsafe file when unwinding the transaction.
            loadRecord()
            errorMessage = markerReadError ?? error.localizedDescription
            return false
        }
    }

    private func canDisconnect(_ target: BuiltInDisconnectRecord, _ eligible: Set<UInt32>) -> Bool {
        guard let online = backend.onlineDisplayIDs() else { return false }
        return target.displayID != 0 && online.contains(target.displayID) &&
            backend.isBuiltin(target.displayID) && backend.identity(target.displayID) == target.identity &&
            online.contains { eligible.contains($0) && backend.kind($0) == .external && backend.isActive($0) }
    }

    @discardableResult public func reconnect() -> Bool {
        if record == nil, markerReadError != nil { loadRecord() }
        guard let target = record else { return markerReadError == nil }
        return reconnect(target)
    }

    private func reconnect(_ target: BuiltInDisconnectRecord) -> Bool {
        var enabled: Bool?
        func restore() throws {
            let success = enable(target)
            enabled = success
            guard success else { throw ConnectionError.couldNotReconnect }
            stopGuard()
        }
        do {
            if let file { try file.remove(target, afterEnabling: restore) } else { try restore() }
            record = nil
            markerReadError = nil
            errorMessage = nil
            return true
        } catch RecoveryJournalError.differentSession {
            errorMessage = RecoveryJournalError.differentSession.localizedDescription
        } catch {
            // A storage error must not disable a known panel's escape route.
            // Never acknowledge the file until we successfully validated it.
            if enabled == nil { try? restore() }
            errorMessage = enabled == true
                ? "La integrada se ha reactivado. Sigue pendiente borrar su marca privada. \(error.localizedDescription)"
                : ConnectionError.couldNotReconnect.localizedDescription
        }
        return false
    }

    /// An armed child has already checked the built-in UUID while it was online.
    /// If the marker became unreadable, its in-memory identity still permits rescue.
    public func recoverFromGuard(displayID: UInt32, identity: UUID) -> Bool {
        let target = BuiltInDisconnectRecord(displayID: displayID, identity: identity)
        if markerReadError != nil { return enable(target) }
        guard let record else {
            // The parent may die between READY and writing the marker. In that
            // window a still-online, active panel has not been disabled.
            if backend.isBuiltin(displayID), backend.identity(displayID) == identity,
               backend.onlineDisplayIDs()?.contains(displayID) == true, backend.isActive(displayID) { return true }
            return enable(target)
        }
        guard record == target else { return false }
        return reconnect(target)
    }

    private func enable(_ target: BuiltInDisconnectRecord) -> Bool {
        guard let online = backend.onlineDisplayIDs() else {
            // An enumeration error does not establish that the old ID is free.
            guard backend.isAvailable, backend.isBuiltin(target.displayID),
                  backend.identity(target.displayID) == target.identity else { return false }
            return backend.setEnabled(displayID: target.displayID, enabled: true)
        }
        // Session end or a previous guard may already have restored the panel,
        // possibly under another ID. Never enable an ID now owned by an external.
        let matches = online.filter { backend.isBuiltin($0) && backend.identity($0) == target.identity }
        if let id = matches.first {
            guard matches.count == 1 else { return false }
            // The original ID can still look active just after a disable. Issue
            // the inverse transaction even in that propagation window.
            // After logout or an OS update the panel may already be back even
            // on a system that no longer exposes the private entry point.
            if (id != target.displayID || !backend.isAvailable) && backend.isActive(id) { return true }
            guard backend.isAvailable else { return false }
            return backend.setEnabled(displayID: id, enabled: true)
        }
        guard backend.isAvailable, !online.contains(target.displayID) else { return false }
        if let uuid = backend.identity(target.displayID), uuid != target.identity { return false }
        return backend.setEnabled(displayID: target.displayID, enabled: true)
    }

    private func loadRecord() {
        guard let file else { return }
        do {
            record = try file.load()
            markerReadError = nil
        } catch { markerReadError = error.localizedDescription; errorMessage = markerReadError }
    }

    private func stopGuard() {
        if guardArmed { watchdog?.stop(); guardArmed = false }
    }

    private enum ConnectionError: LocalizedError {
        case couldNotDisconnect
        case couldNotReconnect
        var errorDescription: String? {
            switch self {
            case .couldNotDisconnect: return "No se pudo desconectar la integrada de forma segura en esta sesión."
            case .couldNotReconnect: return "Pendiente de reconectar la pantalla integrada. Vuelve a intentarlo."
            }
        }
    }
}

private final class DemoConnectionBackend: DisplayConnectionBackend {
    var isAvailable: Bool { true }
    private var connected = true
    func onlineDisplayIDs() -> [UInt32]? { connected ? [1, 2] : [2] }
    func isBuiltin(_ id: UInt32) -> Bool { id == 1 }
    func vendor(_ id: UInt32) -> UInt32 { id == 1 ? 1552 : 19501 }
    func isActive(_ id: UInt32) -> Bool { onlineDisplayIDs()?.contains(id) == true }
    func identity(_ id: UInt32) -> UUID? {
        id == 1 && connected ? DisplayConnectionController.demoBuiltInIdentity : nil
    }
    func setEnabled(displayID: UInt32, enabled: Bool) -> Bool {
        guard displayID == 1 else { return false }
        connected = enabled
        return true
    }
}
