import ScreenCore
import XCTest
@testable import ScreensControl

final class RecoveryKeyListeningStoreTests: XCTestCase {
    @MainActor private func demo() -> DisplayStore {
        let store = DisplayStore(demo: true)
        store.refresh()
        return store
    }

    @MainActor private func pump(_ seconds: TimeInterval = 0.05) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    @MainActor func testVisibleScreensAndAnEmptyListAreNotOff() {
        XCTAssertFalse(DisplayStore(demo: true).allScreensOff)
        let store = demo()
        XCTAssertEqual(store.displays.count, 2)
        XCTAssertFalse(store.allScreensOff)
    }

    @MainActor func testScreensOffModeTurnsEveryScreenOff() {
        let store = demo()
        store.setDisplaysSleepEnabled(true)
        XCTAssertTrue(store.allScreensOff)
        store.setDisplaysSleepEnabled(false)
        XCTAssertFalse(store.allScreensOff)
    }

    @MainActor func testBlackoutCountsOnlyWhenNoScreenIsLeft() {
        let store = demo()
        let builtIn = store.displays.first(where: \.builtIn)!
        let external = store.displays.first { !$0.builtIn }!
        store.toggleBlackout(external.id)
        XCTAssertFalse(store.allScreensOff)
        store.toggleBlackout(builtIn.id)
        XCTAssertTrue(store.allScreensOff)
        store.toggleBlackout(external.id)
        XCTAssertFalse(store.allScreensOff)
    }

    @MainActor func testSuspendedMonitorAndBlackedOutPanelLeaveNoScreen() {
        let store = demo()
        let builtIn = store.displays.first(where: \.builtIn)!
        let external = store.displays.first { !$0.builtIn }!
        store.suspend(external.id, identity: external.stableID)
        XCTAssertEqual(store.displays.first { !$0.builtIn }?.suspended, true)
        XCTAssertFalse(store.allScreensOff)
        store.toggleBlackout(builtIn.id)
        XCTAssertTrue(store.allScreensOff)
    }

    @MainActor func testDarkAdjustmentsCountUntilTheyAreReverted() {
        let store = demo()
        let ids = store.displays.map(\.id)
        store.setBrightness(ids[0], value: 0)
        XCTAssertFalse(store.allScreensOff)
        store.setBrightness(ids[1], value: 0)
        XCTAssertEqual(store.darkAdjustmentNames.count, 2)
        XCTAssertTrue(store.allScreensOff)
        store.revertDarkAdjustments()
        XCTAssertEqual(store.darkAdjustmentNames.count, 0)
        XCTAssertFalse(store.allScreensOff)
    }

    @MainActor func testControllerListensOnlyWhileOffAndForTheTail() {
        let store = demo()
        var clock: TimeInterval = 1_000
        var requests: [Bool] = []
        let controller = RecoveryKeyListeningController(store: store, now: { clock }) { requests.append($0) }
        XCTAssertEqual(requests, [false])

        // Slider changes with a visible screen never ask for the listener.
        store.setBrightness(store.displays[0].id, value: 0.4)
        pump()
        XCTAssertFalse(requests.contains(true))

        store.setDisplaysSleepEnabled(true)
        pump()
        XCTAssertEqual(requests.last, true)

        clock += 600
        store.setDisplaysSleepEnabled(false)
        pump()
        // Still listening: the first press may have been what woke the screens.
        XCTAssertEqual(requests.last, true)

        clock += RecoveryKeyListening.tailAfterVisible - 1
        controller.update()
        XCTAssertEqual(requests.last, true)
        clock += 1
        controller.update()
        XCTAssertEqual(requests.last, false)

        // Nothing brings the listener back while a screen is visible.
        store.toggleBlackout(store.displays[0].id)
        pump()
        XCTAssertEqual(requests.last, false)
        store.toggleBlackout(store.displays[1].id)
        pump()
        XCTAssertEqual(requests.last, true)
    }
}
