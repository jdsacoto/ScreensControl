import XCTest
import ScreenCore

final class RecoveryKeyListeningTests: XCTestCase {
    private typealias Screen = RecoveryKeyListening.Screen
    private let tail = RecoveryKeyListening.tailAfterVisible

    func testVisibleScreensNeverListen() {
        var listening = RecoveryKeyListening()
        for now in [0, 1, 100, 10_000.0] {
            XCTAssertEqual(listening.update(allScreensOff: false, now: now), .init(listen: false))
        }
    }

    func testListensForAsLongAsEveryScreenIsOff() {
        var listening = RecoveryKeyListening()
        for now in [5, 6, 600, 86_400.0] {
            XCTAssertEqual(listening.update(allScreensOff: true, now: now), .init(listen: true))
        }
    }

    func testKeepsListeningForTheTailAfterScreensReturnThenStops() {
        var listening = RecoveryKeyListening()
        _ = listening.update(allScreensOff: true, now: 100)
        XCTAssertEqual(listening.update(allScreensOff: false, now: 100), .init(listen: true, recheckAfter: tail))
        XCTAssertEqual(listening.update(allScreensOff: false, now: 102), .init(listen: true, recheckAfter: tail - 2))
        let last = listening.update(allScreensOff: false, now: 100 + tail - 0.5)
        XCTAssertTrue(last.listen)
        XCTAssertEqual(last.recheckAfter ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(listening.update(allScreensOff: false, now: 100 + tail), .init(listen: false))
        // The tail does not come back by itself once it has ended.
        XCTAssertEqual(listening.update(allScreensOff: false, now: 100 + tail + 1), .init(listen: false))
        XCTAssertEqual(listening.update(allScreensOff: false, now: 101), .init(listen: false))
    }

    func testTailCountsFromTheMomentTheScreensReturnHoweverLongTheyWereOff() {
        var listening = RecoveryKeyListening()
        // Nothing asks while the screens stay off: here, for more than an hour.
        _ = listening.update(allScreensOff: true, now: 10)
        XCTAssertEqual(listening.update(allScreensOff: false, now: 5_000), .init(listen: true, recheckAfter: tail))
        XCTAssertEqual(listening.update(allScreensOff: false, now: 5_000 + tail - 1), .init(listen: true, recheckAfter: 1))
        // Turning the screens off again during the tail starts a fresh one later.
        XCTAssertEqual(listening.update(allScreensOff: true, now: 5_010), .init(listen: true))
        XCTAssertEqual(listening.update(allScreensOff: true, now: 8_000), .init(listen: true))
        XCTAssertEqual(listening.update(allScreensOff: false, now: 9_000), .init(listen: true, recheckAfter: tail))
        XCTAssertEqual(listening.update(allScreensOff: false, now: 9_000 + tail - 1), .init(listen: true, recheckAfter: 1))
        XCTAssertEqual(listening.update(allScreensOff: false, now: 9_000 + tail + 0.01), .init(listen: false))
    }

    func testInvalidOrBackwardClockNeverListensWithVisibleScreens() {
        for now in [TimeInterval.nan, .infinity, -.infinity] {
            var listening = RecoveryKeyListening()
            _ = listening.update(allScreensOff: true, now: 100)
            XCTAssertEqual(listening.update(allScreensOff: false, now: now), .init(listen: false))
            // The invalid reading also gave up the tail.
            XCTAssertEqual(listening.update(allScreensOff: false, now: 101), .init(listen: false))
            // Screens that are off are still listened to without a usable clock,
            // and get their tail once the clock works again.
            XCTAssertEqual(listening.update(allScreensOff: true, now: now), .init(listen: true))
            XCTAssertEqual(listening.update(allScreensOff: false, now: 102), .init(listen: true, recheckAfter: tail))
            // An invalid reading in the middle of a tail ends it.
            XCTAssertEqual(listening.update(allScreensOff: false, now: now), .init(listen: false))
            XCTAssertEqual(listening.update(allScreensOff: false, now: 103), .init(listen: false))
        }
        var listening = RecoveryKeyListening()
        _ = listening.update(allScreensOff: true, now: 100)
        XCTAssertEqual(listening.update(allScreensOff: false, now: 200), .init(listen: true, recheckAfter: tail))
        XCTAssertEqual(listening.update(allScreensOff: false, now: 150), .init(listen: false))
        XCTAssertEqual(listening.update(allScreensOff: false, now: 201), .init(listen: false))
    }

    func testSleepModeMeansEveryScreenIsOffWhateverTheListSays() {
        XCTAssertTrue(RecoveryKeyListening.allScreensOff(sleepModeOn: true, screens: []))
        XCTAssertTrue(RecoveryKeyListening.allScreensOff(sleepModeOn: true, screens: [Screen(), Screen()]))
    }

    func testWithoutSleepModeEveryKnownScreenMustBeOff() {
        let off = [Screen(blackedOut: true), Screen(suspended: true), Screen(disconnected: true), Screen(darkAdjusted: true)]
        for screen in off { XCTAssertFalse(screen.showsImage) }
        XCTAssertTrue(Screen().showsImage)
        XCTAssertTrue(RecoveryKeyListening.allScreensOff(sleepModeOn: false, screens: off))
        for screen in off {
            XCTAssertTrue(RecoveryKeyListening.allScreensOff(sleepModeOn: false, screens: [screen]))
            XCTAssertTrue(RecoveryKeyListening.allScreensOff(sleepModeOn: false, screens: [screen, Screen(blackedOut: true)]))
            // One screen off and one showing an image: not all off.
            XCTAssertFalse(RecoveryKeyListening.allScreensOff(sleepModeOn: false, screens: [screen, Screen()]))
            XCTAssertFalse(RecoveryKeyListening.allScreensOff(sleepModeOn: false, screens: [Screen(), screen]))
        }
        XCTAssertFalse(RecoveryKeyListening.allScreensOff(sleepModeOn: false, screens: [Screen(), Screen()]))
    }

    func testNoKnownScreenIsNotOff() {
        XCTAssertFalse(RecoveryKeyListening.allScreensOff(sleepModeOn: false, screens: []))
    }
}
