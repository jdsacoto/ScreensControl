import XCTest
@testable import ScreenCore

final class BrightnessRecoverySequenceTests: XCTestCase {
    func testThreeDistinctPressesRecoverOnlyOnTheThirdDown() {
        var sequence = BrightnessRecoverySequence()
        XCTAssertFalse(sequence.keyDown(at: 10))
        XCTAssertEqual(sequence.count, 1)
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 10.5))
        XCTAssertEqual(sequence.count, 2)
        sequence.keyUp()
        XCTAssertTrue(sequence.keyDown(at: 11))
        XCTAssertEqual(sequence.count, 0)
    }

    func testHoldingTheKeyAndDuplicateDownsCannotBecomeDistinctPresses() {
        var sequence = BrightnessRecoverySequence()
        XCTAssertFalse(sequence.keyDown(at: 0))
        for step in 1...10 {
            XCTAssertFalse(sequence.keyDown(at: Double(step) * 0.05, isRepeat: true))
            XCTAssertFalse(sequence.keyDown(at: Double(step) * 0.05))
        }
        XCTAssertEqual(sequence.count, 1)
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 0.7))
        sequence.keyUp()
        XCTAssertTrue(sequence.keyDown(at: 0.8))
    }

    func testARepeatWithoutAnInitialDownIsIgnoredUntilTheKeyIsReleased() {
        var sequence = BrightnessRecoverySequence()
        XCTAssertFalse(sequence.keyDown(at: 0, isRepeat: true))
        XCTAssertFalse(sequence.keyDown(at: 0.1))
        XCTAssertEqual(sequence.count, 0)
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 0.2))
        XCTAssertEqual(sequence.count, 1)
    }

    func testWindowIsMeasuredFromTheFirstPressRatherThanBetweenPresses() {
        var sequence = BrightnessRecoverySequence()
        XCTAssertFalse(sequence.keyDown(at: 0))
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 1.5))
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 2.5))
        XCTAssertEqual(sequence.count, 1)
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 3))
        sequence.keyUp()
        XCTAssertTrue(sequence.keyDown(at: 3.5))
    }

    func testZeroTimestampAndTheExactWindowBoundaryAreValid() {
        var sequence = BrightnessRecoverySequence()
        XCTAssertFalse(sequence.keyDown(at: 0))
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 1))
        sequence.keyUp()
        XCTAssertTrue(sequence.keyDown(at: 2))
    }

    func testNonFiniteTimestampsCancelTheGestureWithoutRecovery() {
        for invalidTime in [Double.nan, Double.infinity, -Double.infinity] {
            var sequence = BrightnessRecoverySequence()
            XCTAssertFalse(sequence.keyDown(at: 10))
            sequence.keyUp()
            XCTAssertFalse(sequence.keyDown(at: 10.5))
            sequence.keyUp()
            XCTAssertFalse(sequence.keyDown(at: invalidTime))
            XCTAssertEqual(sequence.count, 0)
            XCTAssertFalse(sequence.keyDown(at: 11))
            XCTAssertEqual(sequence.count, 1)
        }
    }

    func testClockRollbackCancelsRatherThanCompletingTheGesture() {
        var sequence = BrightnessRecoverySequence()
        XCTAssertFalse(sequence.keyDown(at: 10))
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 11))
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 10.5))
        XCTAssertEqual(sequence.count, 0)
        XCTAssertFalse(sequence.keyDown(at: 10.6))
        XCTAssertEqual(sequence.count, 1)
    }

    func testTriggerRetainsHeldStateUntilUpBeforeAnotherSequenceCanBegin() {
        var sequence = BrightnessRecoverySequence(requiredPresses: 1)
        XCTAssertTrue(sequence.keyDown(at: 0))
        XCTAssertEqual(sequence.count, 0)
        XCTAssertFalse(sequence.keyDown(at: 0.1))
        XCTAssertFalse(sequence.keyDown(at: 0.2, isRepeat: true))
        XCTAssertEqual(sequence.count, 0)
        sequence.keyUp()
        XCTAssertTrue(sequence.keyDown(at: 0.3))
    }

    func testCancelDiscardsProgressAndReleasesTheHeldState() {
        var sequence = BrightnessRecoverySequence()
        XCTAssertFalse(sequence.keyDown(at: 0))
        sequence.keyUp()
        XCTAssertFalse(sequence.keyDown(at: 0.5))
        sequence.cancel()
        XCTAssertEqual(sequence.count, 0)
        XCTAssertFalse(sequence.keyDown(at: 1))
        XCTAssertEqual(sequence.count, 1)
    }

    func testCustomConfigurationAndInvalidConfigurationRemainBounded() {
        var custom = BrightnessRecoverySequence(requiredPresses: 2, window: 0.5)
        XCTAssertFalse(custom.keyDown(at: 0))
        custom.keyUp()
        XCTAssertFalse(custom.keyDown(at: 0.6))
        XCTAssertEqual(custom.count, 1)
        custom.keyUp()
        XCTAssertTrue(custom.keyDown(at: 1))

        // Invalid counts are clamped to one; invalid durations use two seconds.
        var invalidCount = BrightnessRecoverySequence(requiredPresses: .min)
        XCTAssertTrue(invalidCount.keyDown(at: 0))
        for invalidWindow in [Double.nan, Double.infinity, -1, 0] {
            var invalid = BrightnessRecoverySequence(requiredPresses: 2, window: invalidWindow)
            XCTAssertFalse(invalid.keyDown(at: 0))
            invalid.keyUp()
            XCTAssertFalse(invalid.keyDown(at: 3))
            XCTAssertEqual(invalid.count, 1)
            invalid.keyUp()
            XCTAssertTrue(invalid.keyDown(at: 4))
        }
    }
}
