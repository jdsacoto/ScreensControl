import Darwin
import XCTest
import ScreenCore
@testable import ScreenHardware

final class DisplayConnectionControllerTests: XCTestCase {
    private let uuid = UUID(uuidString: "DAEADF62-03E0-4BAF-94BB-237A7D383F17")!

    private final class Backend: DisplayConnectionBackend {
        let uuid: UUID
        var isAvailable = true
        var online: [UInt32] = [7, 9]
        var builtinID: UInt32 = 7
        var active: Set<UInt32> = [7, 9]
        var externalVendor: UInt32 = 19501
        var offlineIdentity: UUID?
        var fail = false
        var enumerationFailed = false
        var calls: [String] = []
        init(_ uuid: UUID) { self.uuid = uuid }
        func onlineDisplayIDs() -> [UInt32]? { enumerationFailed ? nil : online }
        func isBuiltin(_ id: UInt32) -> Bool { id == builtinID }
        func vendor(_ id: UInt32) -> UInt32 { isBuiltin(id) ? 1552 : externalVendor }
        func isActive(_ id: UInt32) -> Bool { active.contains(id) }
        func identity(_ id: UInt32) -> UUID? {
            online.contains(id) ? (id == builtinID ? uuid : nil) : offlineIdentity
        }
        func setEnabled(displayID: UInt32, enabled: Bool) -> Bool {
            calls.append("\(displayID):\(enabled)")
            if fail { return false }
            online.removeAll { $0 == displayID }
            if enabled { online.append(displayID) }
            return true
        }
    }

    private final class Watchdog: ConnectionGuard {
        var isRunning = false
        var starts = 0
        var stops = 0
        var onStart: () -> Bool = { true }
        func start(displayID: UInt32, identity: UUID) -> Bool {
            starts += 1
            isRunning = onStart()
            return isRunning
        }
        func stop() { isRunning = false; stops += 1 }
    }

    private func withFixture(_ body: (DisplayConnectionController, Backend, Watchdog, BuiltInDisconnectFile, URL) throws -> Void) throws {
        var canonical = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(FileManager.default.temporaryDirectory.path, &canonical) != nil else {
            throw RecoveryJournalError.invalidLocation
        }
        let root = URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
            .appendingPathComponent("screenscontrol-connection-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("marker")
        let file = try BuiltInDisconnectFile(url: url)
        let backend = Backend(uuid)
        let watchdog = Watchdog()
        let controller = DisplayConnectionController(backend: backend, file: file, watchdog: watchdog)
        try body(controller, backend, watchdog, file, url)
    }

    func testDisconnectedIDAndUUIDSurviveItsRemovalFromOnlineList() throws {
        try withFixture { controller, backend, guardProcess, file, url in
            XCTAssertTrue(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertEqual(backend.calls, ["7:false"])
            XCTAssertEqual(backend.online, [9])
            XCTAssertEqual(controller.record?.displayID, 7)
            XCTAssertEqual(controller.record?.identity, uuid)
            let saved = try file.load()
            XCTAssertEqual(saved, controller.record)
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
            XCTAssertEqual(guardProcess.starts, 1)
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertTrue(controller.reconnect())
            XCTAssertTrue(controller.reconnect())
            XCTAssertEqual(backend.calls, ["7:false", "7:true"])
            XCTAssertEqual(guardProcess.stops, 1)
            XCTAssertNil(controller.record)
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    func testConfigurationFailureRollsBackDurableMarkerAndGuard() throws {
        try withFixture { controller, backend, watchdog, file, _ in
            backend.fail = true
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertEqual(backend.online, [7, 9])
            XCTAssertEqual(backend.calls, ["7:false"])
            XCTAssertEqual(watchdog.stops, 1)
            XCTAssertNil(controller.record)
            let saved = try file.load()
            XCTAssertNil(saved)
        }
    }

    func testFailedReconnectionKeepsRecordAndGuardUntilSuccessfulRetry() throws {
        try withFixture { controller, backend, watchdog, file, _ in
            XCTAssertTrue(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            backend.fail = true
            XCTAssertFalse(controller.reconnect())
            let saved = try file.load()
            XCTAssertEqual(saved?.identity, uuid)
            XCTAssertEqual(saved, controller.record)
            XCTAssertTrue(controller.errorMessage != nil)
            XCTAssertTrue(watchdog.isRunning)
            backend.fail = false
            XCTAssertTrue(controller.reconnect())
            XCTAssertEqual(backend.calls, ["7:false", "7:true", "7:true"])
            XCTAssertNil(controller.record)
        }
    }

    func testGuardRefusalAndLossOfEligibleExternalDuringLaunchPreventMutation() throws {
        try withFixture { controller, backend, watchdog, file, _ in
            watchdog.onStart = { false }
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            watchdog.onStart = { backend.active.remove(9); return true }
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertEqual(backend.calls, [])
            XCTAssertEqual(watchdog.stops, 1)
            let saved = try file.load()
            XCTAssertNil(saved)
        }
    }

    func testActivePlaceholderInEligibleIDsNeverPermitsDisconnect() throws {
        try withFixture { controller, backend, watchdog, file, _ in
            backend.externalVendor = 1970170734
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertTrue(controller.errorMessage?.contains("monitor externo") == true)
            XCTAssertEqual(watchdog.starts, 0)

            // The initial check can also succeed before a topology change during
            // guard startup. The final check must reclassify the eligible ID.
            backend.externalVendor = 19501
            watchdog.onStart = { backend.externalVendor = 1970170734; return true }
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertEqual(watchdog.starts, 1)
            XCTAssertEqual(watchdog.stops, 1)
            XCTAssertEqual(backend.calls, [])
            let saved = try file.load()
            XCTAssertNil(saved)
        }
    }

    func testCancelledAfterGuardReadinessCannotDisable() throws {
        try withFixture { controller, backend, watchdog, file, _ in
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9], stillRequested: { false }))
            XCTAssertEqual(backend.calls, [])
            XCTAssertEqual(watchdog.stops, 1)
            let saved = try file.load()
            XCTAssertNil(saved)
        }
    }

    func testStartupLoadsAndRecoversOfflineIDIncludingMatchingCachedUUID() throws {
        try withFixture { controller, backend, _, file, _ in
            XCTAssertTrue(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            backend.offlineIdentity = uuid
            let next = DisplayConnectionController(backend: backend, file: file, watchdog: Watchdog())
            XCTAssertEqual(next.record?.displayID, 7)
            XCTAssertEqual(backend.calls, ["7:false"])
            XCTAssertTrue(next.reconnect())
            XCTAssertEqual(backend.calls, ["7:false", "7:true"])
            let saved = try file.load()
            XCTAssertNil(saved)
        }
    }

    func testReassignedIDIsRefusedAndAlreadyRestoredRenumberedBuiltinIsRecognized() throws {
        try withFixture { controller, backend, _, _, _ in
            XCTAssertTrue(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            backend.offlineIdentity = UUID()
            XCTAssertFalse(controller.reconnect())
            backend.online.append(7)
            backend.builtinID = 30
            XCTAssertFalse(controller.reconnect())
            backend.online.append(30)
            backend.active.insert(30)
            XCTAssertTrue(controller.reconnect())
            XCTAssertEqual(backend.calls, ["7:false"])
        }
    }

    func testEnumerationFailureRequiresIndependentlyConfirmedBuiltinIdentity() throws {
        try withFixture { controller, backend, _, file, _ in
            backend.enumerationFailed = true
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            backend.enumerationFailed = false
            XCTAssertTrue(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            backend.enumerationFailed = true
            XCTAssertFalse(controller.reconnect())
            XCTAssertEqual(backend.calls, ["7:false"])
            let saved = try file.load()
            XCTAssertEqual(saved?.identity, uuid)
            backend.offlineIdentity = uuid
            backend.builtinID = 30
            XCTAssertFalse(controller.reconnect())
            backend.builtinID = 7
            XCTAssertTrue(controller.reconnect())
            XCTAssertEqual(backend.calls, ["7:false", "7:true"])
        }
    }

    func testDeadGuardRequestsRecoveryAndEOFExplicitlyEnablesEvenIfStillEnumerated() throws {
        try withFixture { controller, backend, watchdog, file, _ in
            XCTAssertTrue(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertFalse(controller.needsGuardRecovery)
            watchdog.isRunning = false
            XCTAssertTrue(controller.needsGuardRecovery)
            backend.online.append(7)
            let helper = DisplayConnectionController(backend: backend, file: file, watchdog: nil)
            XCTAssertTrue(helper.recoverFromGuard(displayID: 7, identity: uuid))
            XCTAssertEqual(backend.calls, ["7:false", "7:true"])
            let saved = try file.load()
            XCTAssertNil(saved)
        }
    }

    func testStartupRecognizesAnAlreadyRestoredPanelWhenTheSymbolIsGone() throws {
        try withFixture { controller, backend, _, file, _ in
            XCTAssertTrue(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            backend.isAvailable = false
            let next = DisplayConnectionController(backend: backend, file: file, watchdog: Watchdog())
            XCTAssertFalse(next.reconnect())
            XCTAssertTrue(next.record != nil)
            backend.online.append(7)
            XCTAssertTrue(next.reconnect())
            XCTAssertEqual(backend.calls, ["7:false"])
            let remaining = try file.load()
            XCTAssertNil(remaining)
        }
    }

    func testImmediateReconnectionExplicitlyEnablesWhileEnumerationStillLags() throws {
        try withFixture { controller, backend, watchdog, file, _ in
            XCTAssertTrue(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            backend.online.append(7)
            XCTAssertTrue(controller.reconnect())
            XCTAssertEqual(backend.calls, ["7:false", "7:true"])
            XCTAssertEqual(watchdog.stops, 1)
            let saved = try file.load()
            XCTAssertNil(saved)
        }
    }

    func testUnavailableWrongTargetAndNoEligibleExternalNeverArmGuard() throws {
        try withFixture { controller, backend, watchdog, _, _ in
            XCTAssertFalse(controller.disconnect(displayID: 9, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: UUID(), eligibleExternalIDs: [9]))
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [8]))
            backend.isAvailable = false
            XCTAssertFalse(controller.isAvailable)
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertEqual(backend.calls, [])
            XCTAssertEqual(watchdog.starts, 0)
        }
    }

    func testMalformedVersionSizeLinksAndPermissionsBlockUseAndPreserveUnsafeFile() throws {
        try withFixture { _, backend, watchdog, file, url in
            let healthy = BuiltInDisconnectRecord(displayID: 7, identity: uuid).data
            let invalid = [Data("2\n7\n\(uuid.uuidString)\n".utf8), Data("1\n0\n\(uuid.uuidString)\n".utf8),
                           Data("1\n7\ninvalid\n".utf8), healthy + Data([0]), Data(repeating: 1, count: 65)]
            for bytes in invalid {
                try bytes.write(to: url)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                let next = DisplayConnectionController(backend: backend, file: file, watchdog: watchdog)
                XCTAssertTrue(next.markerReadError != nil)
                XCTAssertFalse(next.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
                XCTAssertFalse(next.reconnect())
                let untouched = try Data(contentsOf: url)
                XCTAssertEqual(untouched, bytes)
            }
            try healthy.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            let openPermissions = DisplayConnectionController(backend: backend, file: file, watchdog: watchdog)
            XCTAssertTrue(openPermissions.markerReadError != nil)
            let target = url.deletingLastPathComponent().appendingPathComponent("original")
            try FileManager.default.moveItem(at: url, to: target)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: target)
            let symlink = DisplayConnectionController(backend: backend, file: file, watchdog: watchdog)
            XCTAssertTrue(symlink.markerReadError != nil)
            XCTAssertEqual(watchdog.starts, 0)
            XCTAssertEqual(backend.calls, [])
        }
    }

    func testExistingVersionOneColorJournalRemainsReadableAndByteIdentical() throws {
        try withFixture { controller, _, _, _, markerURL in
            let url = markerURL.deletingLastPathComponent().appendingPathComponent("recovery-v1.json")
            let data = Data("""
                {"version":1,"sessionID":"720234C0-A787-4CAB-BC9B-60341B6AEC63","displays":[{"identity":"\(uuid.uuidString)","vcps":[],"gammaModified":true}]}
                """.utf8)
            try data.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            XCTAssertTrue(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            let oldJournal = try RecoveryJournalFile(url: url).load()
            XCTAssertEqual(oldJournal?.version, 1)
            XCTAssertEqual(oldJournal?.displays.first?.identity, uuid)
            XCTAssertEqual(oldJournal?.displays.first?.gammaModified, true)
            XCTAssertTrue(controller.reconnect())
            let preserved = try Data(contentsOf: url)
            XCTAssertEqual(preserved, data)
        }
    }

    func testFailureWritingMarkerAfterStartingGuardDoesNotDisable() throws {
        try withFixture { controller, backend, watchdog, _, url in
            try FileManager.default.createSymbolicLink(at: url, withDestinationURL: url.appendingPathExtension("missing"))
            XCTAssertFalse(controller.disconnect(displayID: 7, identity: uuid, eligibleExternalIDs: [9]))
            XCTAssertTrue(controller.markerReadError != nil)
            XCTAssertEqual(watchdog.stops, 1)
            XCTAssertEqual(backend.calls, [])
        }
    }
}
