import XCTest
@testable import ScreenCore

final class LatestValueBufferTests: XCTestCase {
    func testBurstBeforeDispatchKeepsOnlyTheLatestValue() {
        var buffer = LatestValueBuffer<Int>()
        XCTAssertFalse(buffer.hasPending)
        XCTAssertNil(buffer.takeNext())
        XCTAssertFalse(buffer.isInFlight)

        for value in 0...100 {
            buffer.offer(value)
        }

        XCTAssertTrue(buffer.hasPending)
        XCTAssertEqual(buffer.takeNext(), 100)
        XCTAssertTrue(buffer.isInFlight)
        XCTAssertFalse(buffer.hasPending)
    }

    func testEditsDuringActiveOperationCannotStartAnotherOperation() {
        var buffer = LatestValueBuffer<Int>()
        buffer.offer(10)
        XCTAssertEqual(buffer.takeNext(), 10)

        for value in 11...20 {
            buffer.offer(value)
            XCTAssertNil(buffer.takeNext())
            XCTAssertTrue(buffer.isInFlight)
        }

        XCTAssertTrue(buffer.hasPending)
        buffer.complete()
        XCTAssertFalse(buffer.isInFlight)
        XCTAssertEqual(buffer.takeNext(), 20)
        XCTAssertTrue(buffer.isInFlight)
        XCTAssertFalse(buffer.hasPending)
        buffer.complete()
        XCTAssertNil(buffer.takeNext())
    }

    func testFinalValueIsSentOnceAfterTheActiveOperationCompletes() {
        var buffer = LatestValueBuffer<Double>()
        buffer.offer(0.2)
        XCTAssertEqual(buffer.takeNext(), 0.2)
        buffer.offer(0.4)
        buffer.offer(0.75)

        XCTAssertNil(buffer.takeNext())
        buffer.complete()
        XCTAssertEqual(buffer.takeNext(), 0.75)
        XCTAssertNil(buffer.takeNext())
        buffer.complete()
        XCTAssertNil(buffer.takeNext())
        XCTAssertFalse(buffer.hasPending)
        XCTAssertFalse(buffer.isInFlight)
    }

    func testCancellingQueuedEditsDoesNotCancelTheActiveOperation() {
        var buffer = LatestValueBuffer<String>()
        buffer.offer("active")
        XCTAssertEqual(buffer.takeNext(), "active")
        buffer.offer("obsolete")
        buffer.cancelPending()

        XCTAssertTrue(buffer.isInFlight)
        XCTAssertFalse(buffer.hasPending)
        XCTAssertNil(buffer.takeNext())
        buffer.offer("replacement")
        XCTAssertTrue(buffer.hasPending)
        XCTAssertNil(buffer.takeNext())
        buffer.complete()
        XCTAssertEqual(buffer.takeNext(), "replacement")
    }

    func testNilCanBeAQueuedValueWhenTheGenericValueIsOptional() {
        var buffer = LatestValueBuffer<Int?>()
        buffer.offer(nil)
        XCTAssertTrue(buffer.hasPending)
        let next: Int?? = buffer.takeNext()
        XCTAssertTrue(next != nil)
        XCTAssertNil(next!)
        XCTAssertTrue(buffer.isInFlight)
    }

    func testCadenceMeasuresTimeBetweenStartsRatherThanCompletions() {
        XCTAssertEqual(ControlCadence.delay(now: 10, lastStarted: nil, minimumInterval: 0.1), 0)
        // A quick operation ends after 20 ms: wait the remaining 80 ms.
        XCTAssertEqual(ControlCadence.delay(now: 10.02, lastStarted: 10, minimumInterval: 0.1), 0.08, accuracy: 0.000001)
        // A slow operation ends after 200 ms: dispatch immediately, with no extra
        // post-completion pause that would make dragging feel unresponsive.
        XCTAssertEqual(ControlCadence.delay(now: 10.2, lastStarted: 10, minimumInterval: 0.1), 0)
        XCTAssertEqual(ControlCadence.delay(now: 10.1, lastStarted: 10, minimumInterval: 0.1), 0)
    }

    func testCadenceRejectsInvalidInputsAndNeverProducesNegativeOrInfiniteDelays() {
        XCTAssertEqual(ControlCadence.delay(now: .nan, lastStarted: 10, minimumInterval: 0.1), 0)
        XCTAssertEqual(ControlCadence.delay(now: 10, lastStarted: .infinity, minimumInterval: 0.1), 0)
        XCTAssertEqual(ControlCadence.delay(now: 10, lastStarted: 10, minimumInterval: .infinity), 0)
        XCTAssertEqual(ControlCadence.delay(now: 10, lastStarted: 10, minimumInterval: -1), 0)
        XCTAssertEqual(ControlCadence.delay(now: 8, lastStarted: 10, minimumInterval: -1), 1)
        XCTAssertEqual(ControlCadence.delay(now: 0, lastStarted: .greatestFiniteMagnitude, minimumInterval: .greatestFiniteMagnitude), 0)
    }
}
