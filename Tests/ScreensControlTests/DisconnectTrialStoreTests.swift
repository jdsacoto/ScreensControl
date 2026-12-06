import Combine
import CoreGraphics
import ScreenCore
import XCTest
@testable import ScreensControl

final class DisconnectTrialStoreTests: XCTestCase {
    @MainActor
    private final class DemoTrial {
        private final class Clock { var now: TimeInterval = 0 }
        private let clock = Clock()
        let store: DisplayStore
        private var observation: AnyCancellable?
        private(set) var notice: DisconnectTrialNotice?
        private(set) var publishedSeconds: [Int?] = []

        init() {
            store = DisplayStore(demo: true, trial: BuiltInDisconnectTrial(now: { [clock] in clock.now }))
            let external = DisconnectTrialNotice.Screen(id: 2, isBuiltIn: false,
                visibleFrame: CGRect(x: 100, y: 20, width: 1200, height: 800), isMain: true)
            observation = store.$disconnectTrialSeconds.sink { [weak self] seconds in
                self?.publishedSeconds.append(seconds)
                self?.notice = DisconnectTrialNotice.presentation(disconnectTrialSeconds: seconds, screens: [external])
            }
        }

        var builtInDisconnected: Bool? { store.displays.first(where: \.builtIn)?.disconnected }

        func start() {
            store.start()
            XCTAssertTrue(waitUntil { !self.store.displays.isEmpty })
            store.toggleBuiltInDisconnect()
            XCTAssertTrue(waitUntil { self.store.disconnectTrialSeconds == 15 })
            XCTAssertEqual(builtInDisconnected, true)
            XCTAssertEqual(notice?.screenID, 2)
        }

        func advance(to seconds: TimeInterval) { clock.now = seconds }

        // The demo backend delivers its completion on main. Pump the run loop
        // so the real store timer and queued callbacks both get to run.
        func waitUntil(_ condition: () -> Bool) -> Bool {
            let timeout = ProcessInfo.processInfo.systemUptime + 3
            while !condition() && ProcessInfo.processInfo.systemUptime < timeout {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
            }
            return condition()
        }
    }

    @MainActor func testToggleRequestsNoticeAndConfirmationKeepsBuiltInDisconnected() {
        let demo = DemoTrial()
        demo.start()
        demo.store.confirmBuiltInDisconnect()
        XCTAssertNil(demo.store.disconnectTrialSeconds)
        XCTAssertNil(demo.notice)
        // Cross the original deadline and allow the store's 250 ms timer
        // and any reconnection it requested to complete.
        demo.advance(to: 16)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        XCTAssertEqual(demo.builtInDisconnected, true)
        // Release the simulated connection and its timer.
        demo.store.setBuiltInDisconnected(false)
        XCTAssertTrue(demo.waitUntil { demo.builtInDisconnected == false })
    }

    @MainActor func testExpiryClearsNoticeAndReconnectsBuiltIn() {
        let demo = DemoTrial()
        demo.start()
        demo.advance(to: 14)
        XCTAssertTrue(demo.waitUntil { demo.notice?.countdownText == "Se reconectará en 1 s" })
        demo.advance(to: 15)
        XCTAssertTrue(demo.waitUntil { demo.builtInDisconnected == false })
        XCTAssertTrue(demo.publishedSeconds.contains(0))
        XCTAssertNil(demo.store.disconnectTrialSeconds)
        XCTAssertNil(demo.notice)
    }

    @MainActor func testReconnectNowClearsNoticeBeforeExpiry() {
        let demo = DemoTrial()
        demo.start()
        demo.store.setBuiltInDisconnected(false)
        XCTAssertTrue(demo.waitUntil { demo.builtInDisconnected == false })
        XCTAssertNil(demo.store.disconnectTrialSeconds)
        XCTAssertNil(demo.notice)
    }
}
