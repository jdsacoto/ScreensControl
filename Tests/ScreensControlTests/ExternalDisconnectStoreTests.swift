import Darwin
import ScreenCore
import XCTest
@testable import ScreenHardware
@testable import ScreensControl

final class ExternalDisconnectStoreTests: XCTestCase {
    /// A built-in panel (1) and one real monitor (3). Either can be disabled.
    private final class Backend: DisplayConnectionBackend {
        let isAvailable = true
        let panelIdentity = UUID()
        let monitorIdentity = UUID()
        private let lock = NSLock()
        private var disabled: Set<UInt32> = []
        private var lidClosed = false
        private var failEnable = false
        private var changes: [String] = []

        var calls: [String] { lock.withLock { changes } }
        func closeLid() { lock.withLock { lidClosed = true } }
        func setEnableFails(_ fails: Bool) { lock.withLock { failEnable = fails } }

        func onlineDisplayIDs() -> [UInt32]? {
            lock.withLock { [1, 3].filter { !disabled.contains($0) && !($0 == 1 && lidClosed) } }
        }
        func isBuiltin(_ id: UInt32) -> Bool { id == 1 }
        func vendor(_ id: UInt32) -> UInt32 { id == 1 ? 1552 : 19501 }
        func isActive(_ id: UInt32) -> Bool { onlineDisplayIDs()?.contains(id) == true }
        func identity(_ id: UInt32) -> UUID? {
            guard isActive(id) else { return nil }
            return id == 1 ? panelIdentity : monitorIdentity
        }
        func setEnabled(displayID: UInt32, enabled: Bool) -> Bool {
            lock.withLock {
                changes.append("\(displayID):\(enabled)")
                if enabled && failEnable { return false }
                if enabled { disabled.remove(displayID) } else { disabled.insert(displayID) }
                return true
            }
        }

        func drawable() -> [DisplayItem] {
            (onlineDisplayIDs() ?? []).map { id in
                DisplayItem(id: id, stableID: identity(id)?.uuidString ?? "display-\(id)",
                    name: id == 1 ? "Integrada" : "Monitor físico",
                    builtIn: id == 1, isMain: id == 1, resolution: "", backend: .software,
                    gammaSupported: false, settings: DisplaySettings())
            }
        }
    }

    @MainActor private final class Fixture {
        final class Clock { var now: TimeInterval = 0; var idle: TimeInterval = 0 }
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
                .appendingPathComponent("screenscontrol-external-\(UUID().uuidString)", isDirectory: true)
            file = try BuiltInDisconnectFile(url: directory.appendingPathComponent("marker"))
            let controller = DisplayConnectionController(backend: backend, file: file, watchdog: nil)
            store = DisplayStore(demo: true, topology: backend, drawableDisplays: backend.drawable,
                connection: controller, connectionNow: { [clock] in clock.now }, inputIdle: { [clock] in clock.idle },
                allowExternalDisconnect: true)
            store.start()
            waitUntil { self.store.displays.count == 2 }
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        var monitor: DisplayItem? { store.displays.first { !$0.builtIn } }

        func waitUntil(_ condition: () -> Bool) {
            let end = ProcessInfo.processInfo.systemUptime + 3
            while !condition() && ProcessInfo.processInfo.systemUptime < end {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            XCTAssertTrue(condition())
        }

        func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

        func disconnectMonitorAndKeep() throws {
            let monitor = try XCTUnwrap(self.monitor)
            XCTAssertNil(store.disconnectBlockedReason(for: monitor))
            store.setDisplayDisconnected(monitor, true)
            waitUntil { self.store.disconnectTrialSeconds == 15 }
            store.confirmBuiltInDisconnect()
            XCTAssertNil(store.disconnectTrialSeconds)
            let saved = try file.load()
            XCTAssertEqual(saved, BuiltInDisconnectRecord(displayID: 3, identity: backend.monitorIdentity, isBuiltIn: false))
            XCTAssertEqual(backend.onlineDisplayIDs(), [1])
            XCTAssertEqual(backend.calls, ["3:false"])
        }

        func checkReconnected() throws {
            waitUntil { !self.store.controlsBlocked && self.store.displays.allSatisfy { !$0.disconnected } }
            XCTAssertEqual(backend.calls, ["3:false", "3:true"])
            let saved = try file.load()
            XCTAssertNil(saved)
        }
    }

    @MainActor func testMonitorIsDisconnectedListedAndReconnectedWithItsShortcut() throws {
        let f = try Fixture()
        try f.disconnectMonitorAndKeep()
        XCTAssertEqual(f.monitor?.disconnected, true)
        XCTAssertEqual(f.monitor?.name, "Monitor físico · desconectado")
        XCTAssertEqual(f.store.disconnectedTitle, "Monitor físico desconectado")
        XCTAssertFalse(f.store.disconnectedIsBuiltIn)
        XCTAssertEqual(f.store.visibleDisconnectExternalIDs, [1])
        XCTAssertEqual(f.store.displays.first(where: \.builtIn)?.disconnected, false)
        f.store.toggleExternalDisconnect()
        try f.checkReconnected()
        XCTAssertEqual(f.monitor?.name, "Monitor físico")
    }

    @MainActor func testOnlyOneDisplayCanBeDisconnectedAtATime() throws {
        let f = try Fixture()
        try f.disconnectMonitorAndKeep()
        XCTAssertEqual(f.store.builtInDisconnectBlockedReason, "Ya hay otra pantalla desconectada. Reconéctala primero.")
        // The built-in shortcut reconnects whatever is disconnected instead of stacking.
        f.store.toggleBuiltInDisconnect()
        try f.checkReconnected()
    }

    @MainActor func testClosingTheLidBringsTheMonitorBackAtTheNextCheck() throws {
        let f = try Fixture()
        try f.disconnectMonitorAndKeep()
        f.backend.closeLid()
        f.clock.now = 2.1
        try f.checkReconnected()
        XCTAssertEqual(f.backend.onlineDisplayIDs(), [3])
    }

    @MainActor func testRepeatedTogglesNeverCountAsCableCyclesOfTheRescueSequence() throws {
        let f = try Fixture()
        for _ in 0..<3 {
            let monitor = try XCTUnwrap(f.monitor)
            f.store.setDisplayDisconnected(monitor, true)
            f.waitUntil { self.isDisconnected(f) && !f.store.controlsBlocked }
            f.store.handleDisplayTopologyChange()
            XCTAssertEqual(f.store.recoveryCycles, 0)
            f.store.toggleExternalDisconnect()
            f.waitUntil { !f.store.controlsBlocked && f.store.displays.allSatisfy { !$0.disconnected } }
            f.store.handleDisplayTopologyChange()
            XCTAssertEqual(f.store.recoveryCycles, 0)
        }
        XCTAssertEqual(f.backend.calls, ["3:false", "3:true", "3:false", "3:true", "3:false", "3:true"])
    }

    @MainActor private func isDisconnected(_ f: Fixture) -> Bool { f.monitor?.disconnected == true }

    @MainActor func testInputAfterAPauseReconnectsOnlyWhenTheOptionIsOn() throws {
        let f = try Fixture()
        try f.disconnectMonitorAndKeep()
        f.clock.idle = 30
        f.pump(0.6)
        f.clock.idle = 0.1
        f.pump(0.6)
        XCTAssertEqual(f.backend.calls, ["3:false"])

        f.store.wakeOnInputEnabled = true
        f.clock.idle = 0.1 // still typing: nothing may happen
        f.pump(0.6)
        XCTAssertEqual(f.backend.calls, ["3:false"])
        f.clock.idle = 30
        f.pump(0.6)
        XCTAssertEqual(f.backend.calls, ["3:false"])
        f.clock.idle = 0.1
        try f.checkReconnected()
    }

    @MainActor func testInputDuringTheTrialDoesNotReconnect() throws {
        let f = try Fixture()
        f.store.wakeOnInputEnabled = true
        let monitor = try XCTUnwrap(f.monitor)
        f.store.setDisplayDisconnected(monitor, true)
        f.waitUntil { f.store.disconnectTrialSeconds == 15 }
        f.clock.idle = 30
        f.pump(0.6)
        f.clock.idle = 0.1
        f.pump(0.6)
        XCTAssertEqual(f.backend.calls, ["3:false"])
        XCTAssertNotNil(f.store.disconnectTrialSeconds)
        f.store.setBuiltInDisconnected(false)
        try f.checkReconnected()
    }

    @MainActor func testFailedReconnectionOffersToForgetTheMonitorWithoutAnotherWrite() throws {
        let f = try Fixture()
        try f.disconnectMonitorAndKeep()
        f.backend.setEnableFails(true)
        f.store.toggleExternalDisconnect()
        f.waitUntil { f.store.externalReconnectFailed }
        let saved = try f.file.load()
        XCTAssertNotNil(saved)
        let calls = f.backend.calls
        f.store.forgetDisconnectedExternal()
        f.waitUntil { !f.store.externalReconnectFailed }
        XCTAssertEqual(f.backend.calls, calls)
        let cleared = try f.file.load()
        XCTAssertNil(cleared)
    }

    @MainActor func testTheAppItselfNeverDisconnectsAnExternalMonitor() {
        let store = DisplayStore(demo: true)
        store.start()
        let end = ProcessInfo.processInfo.systemUptime + 3
        while store.displays.count < 2 && ProcessInfo.processInfo.systemUptime < end {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        guard let monitor = store.displays.first(where: { !$0.builtIn }) else { XCTAssertTrue(false); return }
        XCTAssertFalse(store.allowExternalDisconnect)
        XCTAssertEqual(store.disconnectBlockedReason(for: monitor), "Desactivado: en la prueba real el monitor no volvió a encenderse.")
        store.setDisplayDisconnected(monitor, true)
        store.toggleExternalDisconnect()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.4))
        XCTAssertTrue(store.displays.allSatisfy { !$0.disconnected })
        XCTAssertNil(store.disconnectTrialSeconds)
    }

    @MainActor func testMonitorCannotBeDisconnectedWithoutAnotherVisibleDisplay() throws {
        let f = try Fixture()
        f.backend.closeLid()
        f.store.refresh()
        f.waitUntil { f.store.displays.count == 1 }
        let monitor = try XCTUnwrap(f.monitor)
        XCTAssertEqual(f.store.disconnectBlockedReason(for: monitor), "Se necesita otra pantalla conectada, activa y con imagen visible.")
        f.store.setDisplayDisconnected(monitor, true)
        f.pump(0.3)
        XCTAssertTrue(f.backend.calls.isEmpty)
    }
}
