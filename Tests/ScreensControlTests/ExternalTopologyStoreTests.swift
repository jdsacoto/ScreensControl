import Darwin
import ScreenCore
import XCTest
@testable import ScreenHardware
@testable import ScreensControl

final class ExternalTopologyStoreTests: XCTestCase {
    /// The store reads on main and the controller configures on its serial queue.
    /// Both see the same simulated online list, including after an enable.
    private final class Backend: DisplayConnectionBackend {
        let isAvailable = true
        let panelIdentity = UUID()
        let monitorIdentity = UUID()
        private let lock = NSLock()
        private var panelOnline = true
        private var external: UInt32 = 3
        private var changes: [String] = []
        private var reads = 0

        var calls: [String] { lock.withLock { changes } }
        var onlineReadCount: Int { lock.withLock { reads } }
        func replaceExternal(with id: UInt32) { lock.withLock { external = id } }

        func onlineDisplayIDs() -> [UInt32]? {
            lock.withLock {
                reads += 1
                return panelOnline ? [1, external] : [external]
            }
        }
        func isBuiltin(_ id: UInt32) -> Bool { id == 1 }
        func vendor(_ id: UInt32) -> UInt32 {
            if id == 1 { return 1552 }
            return id == 3 ? 19501 : 0x756E6B6E
        }
        func isActive(_ id: UInt32) -> Bool { lock.withLock { id == 1 ? panelOnline : id == external } }
        func identity(_ id: UInt32) -> UUID? {
            if id == 1 { return isActive(id) ? panelIdentity : nil }
            return id == 3 ? monitorIdentity : nil
        }
        func setEnabled(displayID: UInt32, enabled: Bool) -> Bool {
            lock.withLock {
                changes.append("\(displayID):\(enabled)")
                guard displayID == 1 else { return false }
                panelOnline = enabled
                return true
            }
        }

        func drawable() -> [DisplayItem] {
            (onlineDisplayIDs() ?? []).map { id in
                DisplayItem(id: id, stableID: identity(id)?.uuidString ?? "display-\(id)",
                    name: id == 1 ? "Integrada" : (id == 3 ? "Monitor físico" : "Relleno"),
                    builtIn: id == 1, isMain: true, resolution: id == 3 ? "3440 × 1440" : "1920 × 1080",
                    backend: .software, gammaSupported: false, settings: DisplaySettings())
            }
        }
    }

    @MainActor private final class Fixture {
        final class Clock { var now: TimeInterval = 0 }
        let clock = Clock()
        let backend = Backend()
        let directory: URL
        let file: BuiltInDisconnectFile
        let store: DisplayStore

        init() throws {
            var path = [CChar](repeating: 0, count: Int(PATH_MAX))
            guard realpath(FileManager.default.temporaryDirectory.path, &path) != nil else {
                throw RecoveryJournalError.invalidLocation
            }
            directory = URL(fileURLWithPath: String(cString: path), isDirectory: true)
                .appendingPathComponent("screenscontrol-topology-\(UUID().uuidString)", isDirectory: true)
            file = try BuiltInDisconnectFile(url: directory.appendingPathComponent("marker"))
            let controller = DisplayConnectionController(backend: backend, file: file, watchdog: nil)
            store = DisplayStore(demo: true, topology: backend, drawableDisplays: backend.drawable,
                connection: controller, connectionNow: { [clock] in clock.now })
            store.start()
            waitUntil { self.store.displays.count == 2 }
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        func waitUntil(_ condition: () -> Bool) {
            let end = ProcessInfo.processInfo.systemUptime + 3
            while !condition() && ProcessInfo.processInfo.systemUptime < end {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            XCTAssertTrue(condition())
        }

        func disconnectAndKeep() throws {
            XCTAssertNil(store.builtInDisconnectBlockedReason)
            store.toggleBuiltInDisconnect()
            waitUntil { self.store.disconnectTrialSeconds == 15 }
            store.confirmBuiltInDisconnect()
            let saved = try file.load()
            XCTAssertEqual(saved?.displayID, 1)
            XCTAssertEqual(backend.onlineDisplayIDs(), [3])
            XCTAssertEqual(backend.calls, ["1:false"])
            XCTAssertEqual(store.displays.first(where: \.builtIn)?.disconnected, true)
        }

        func checkReconnected() throws {
            waitUntil { !self.store.controlsBlocked && self.store.displays.first(where: \.builtIn)?.disconnected == false }
            XCTAssertEqual(backend.calls, ["1:false", "1:true"])
            let saved = try file.load()
            XCTAssertNil(saved)
        }
    }

    @MainActor func testRemovalLeavesOnlyNewPlaceholderAndReenablesRecordedPanelOnce() throws {
        let f = try Fixture()
        try f.disconnectAndKeep()
        f.backend.replaceExternal(with: 7)
        XCTAssertEqual(f.backend.onlineDisplayIDs(), [7])
        f.store.handleDisplayTopologyChange()
        f.store.handleDisplayTopologyChange()
        f.store.handleWake()
        try f.checkReconnected()
        XCTAssertEqual(f.store.displays.map(\.id), [1])
        XCTAssertEqual(f.store.externalMonitorNames, [])
    }

    @MainActor func testWakeWithOnlyPlaceholderReenablesRecordedPanelOnce() throws {
        let f = try Fixture()
        try f.disconnectAndKeep()
        f.backend.replaceExternal(with: 8)
        f.store.handleWake()
        f.store.handleWake()
        try f.checkReconnected()
    }

    @MainActor func testTopologyAndWakeWithRealMonitorKeepMarker() throws {
        let f = try Fixture()
        try f.disconnectAndKeep()
        f.store.handleDisplayTopologyChange()
        f.store.handleWake()
        f.waitUntil { !f.store.controlsBlocked }
        let saved = try f.file.load()
        XCTAssertEqual(saved?.displayID, 1)
        XCTAssertEqual(f.backend.calls, ["1:false"])
        f.store.setBuiltInDisconnected(false)
        try f.checkReconnected()
    }

    @MainActor func testConnectionTimerCatchesRemovalWithoutNotificationAtNextTwoSecondCheck() throws {
        let f = try Fixture()
        try f.disconnectAndKeep()
        let reads = f.backend.onlineReadCount
        f.clock.now = 1.99
        f.store.tickConnection()
        XCTAssertEqual(f.backend.onlineReadCount, reads)
        f.clock.now = 2
        f.store.tickConnection()
        XCTAssertEqual(f.backend.onlineReadCount, reads + 1)
        XCTAssertEqual(f.backend.calls, ["1:false"])
        f.backend.replaceExternal(with: 7)
        f.clock.now = 3.99
        f.store.tickConnection()
        XCTAssertEqual(f.backend.onlineReadCount, reads + 1)
        f.clock.now = 4
        f.store.tickConnection()
        try f.checkReconnected()
        let after = f.backend.onlineReadCount
        f.clock.now = 100
        f.store.tickConnection()
        XCTAssertEqual(f.backend.onlineReadCount, after)
    }

    @MainActor func testOnlyRealExternalIsListedNamedCountedAndEligible() throws {
        let f = try Fixture()
        f.backend.replaceExternal(with: 7)
        f.store.refresh()
        XCTAssertEqual(f.store.displays.map(\.id), [1])
        XCTAssertEqual(f.store.visibleCount, 1)
        XCTAssertEqual(f.store.externalMonitorNames, [])
        XCTAssertTrue(f.store.visibleDisconnectExternalIDs.isEmpty)
        XCTAssertEqual(f.store.builtInDisconnectBlockedReason, "Se necesita un monitor externo conectado, activo y con imagen visible.")
        f.store.toggleBuiltInDisconnect()
        XCTAssertEqual(f.backend.calls, [])
        f.backend.replaceExternal(with: 3)
        f.store.refresh()
        XCTAssertEqual(f.store.displays.map(\.id), [1, 3])
        XCTAssertEqual(f.store.externalMonitorNames, ["Monitor físico"])
        XCTAssertEqual(f.store.visibleCount, 2)
        XCTAssertEqual(f.store.visibleDisconnectExternalIDs, [3])
        XCTAssertNil(f.store.builtInDisconnectBlockedReason)
    }

    @MainActor func testTwoPhysicalCableCyclesRecognizeBothPlaceholderIDsAsRemoved() throws {
        let f = try Fixture()
        try f.disconnectAndKeep()
        f.backend.replaceExternal(with: 7)
        f.store.handleDisplayTopologyChange()
        try f.checkReconnected()
        f.backend.replaceExternal(with: 3)
        f.store.handleDisplayTopologyChange()
        XCTAssertEqual(f.store.recoveryCycles, 1)
        f.backend.replaceExternal(with: 8)
        f.store.handleDisplayTopologyChange()
        XCTAssertEqual(f.store.recoveryCycles, 1)
        f.backend.replaceExternal(with: 3)
        f.store.handleDisplayTopologyChange()
        XCTAssertTrue(f.store.status.contains("Dos ciclos de monitor externo detectados"))
        XCTAssertEqual(f.backend.calls, ["1:false", "1:true"])
    }
}
