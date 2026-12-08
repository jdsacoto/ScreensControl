import XCTest
import ScreenCore

final class InputWakeTests: XCTestCase {
    func testActivityRightAfterDisconnectingNeverWakes() {
        var wake = InputWake()
        for idle in [0, 0.2, 0.9, 2, 4.9, 0.1, 0.5] { XCTAssertFalse(wake.observe(idle: idle)) }
        XCTAssertFalse(wake.isArmed)
    }

    func testFirstActivityAfterAPauseWakesExactlyOnce() {
        var wake = InputWake()
        XCTAssertFalse(wake.observe(idle: 5))
        XCTAssertTrue(wake.isArmed)
        XCTAssertFalse(wake.observe(idle: 30))
        XCTAssertFalse(wake.observe(idle: 1))
        XCTAssertTrue(wake.observe(idle: 0.2))
        XCTAssertFalse(wake.isArmed)
        XCTAssertFalse(wake.observe(idle: 0.1))
    }

    func testResetDisarmsAndInvalidReadingsAreIgnored() {
        var wake = InputWake()
        XCTAssertFalse(wake.observe(idle: 60))
        wake.reset()
        XCTAssertFalse(wake.observe(idle: 0))
        XCTAssertFalse(wake.observe(idle: .nan))
        XCTAssertFalse(wake.observe(idle: -1))
        XCTAssertFalse(wake.observe(idle: .infinity))
        XCTAssertFalse(wake.isArmed)
    }
}
