import XCTest
@testable import ScreenCore

final class ExternalDisplayRecoverySequenceTests: XCTestCase {
    func testBuiltInDisconnectAndReconnectDoNotAdvanceExternalRecovery() {
        func externalSnapshot(_ online: [String]) -> Set<String> {
            Set(ExternalDisplayRecoverySequence.externalIDs(in: online) { $0 == "built-in" ? .builtIn : .external })
        }
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: externalSnapshot(["built-in", "external"]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: externalSnapshot(["external"])))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: externalSnapshot(["built-in", "external"])))
        XCTAssertEqual(sequence.completedCycles, 0)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: externalSnapshot(["built-in"])))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: externalSnapshot(["external"])))
        XCTAssertEqual(sequence.completedCycles, 1)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: externalSnapshot(["built-in", "external"])))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: externalSnapshot(["built-in"])))
        XCTAssertTrue(sequence.observe(connectedExternalIDs: externalSnapshot(["built-in", "external"])))
    }

    func testRealMonitorReplacedBySuccessivePlaceholdersCountsTwoCycles() {
        func snapshot(_ online: [UInt32]) -> Set<String> {
            let external = ExternalDisplayRecoverySequence.externalIDs(in: online) { id in
                DisplayKind(isBuiltIn: false, vendor: id == 3 ? 19501 : 1970170734)
            }
            return Set(external.map(String.init))
        }
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: snapshot([3]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: snapshot([7])))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: snapshot([3])))
        XCTAssertEqual(sequence.completedCycles, 1)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: snapshot([8])))
        XCTAssertTrue(sequence.observe(connectedExternalIDs: snapshot([3])))
        XCTAssertEqual(sequence.completedCycles, 2)
    }

    func testTwoCompleteCyclesTriggerRecoveryOnceAndDisarm() {
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: ["external"])
        XCTAssertTrue(sequence.isArmed)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
        XCTAssertEqual(sequence.completedCycles, 1)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertTrue(sequence.observe(connectedExternalIDs: ["external"]))
        XCTAssertEqual(sequence.completedCycles, 2)
        XCTAssertFalse(sequence.isArmed)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
    }

    func testDuplicateNotificationsCannotTurnOneCycleIntoTwo() {
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: ["external"])
        for _ in 0..<10 {
            XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
        }
        for _ in 0..<10 {
            XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        }
        for _ in 0..<10 {
            XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
        }
        XCTAssertEqual(sequence.completedCycles, 1)
        XCTAssertTrue(sequence.isArmed)
    }

    func testReorderedIDsDoNotRepresentAConnectionChange() {
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: Set(["left", "right"]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: Set(["right", "left"])))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: Set(["left", "right", "left"])))
        XCTAssertEqual(sequence.completedCycles, 0)
        XCTAssertTrue(sequence.isArmed)
    }

    func testAFirstDisconnectAloneDoesNotCountAsACompletedCycle() {
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: ["left", "right"])
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["left"]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertEqual(sequence.completedCycles, 0)
        // Partial restoration still leaves part of the original topology absent.
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["left"]))
        XCTAssertEqual(sequence.completedCycles, 0)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["left", "right"]))
        XCTAssertEqual(sequence.completedCycles, 1)
    }

    func testAttachingAndRemovingAnExtraDisplayDoesNotCycleOriginalDisplays() {
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: ["original"])
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["original", "extra"]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["original"]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["original", "other"]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["original"]))
        XCTAssertEqual(sequence.completedCycles, 0)
    }

    func testAReplacementIDCanReconnectAfterAnObservedDisconnect() {
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: ["old-id"])
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["replacement-id"]))
        XCTAssertEqual(sequence.completedCycles, 1)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertTrue(sequence.observe(connectedExternalIDs: ["another-id"]))
    }

    func testIDSwapsWithoutATopologyGapDoNotCountOrCreateAStaleReference() {
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: ["old-id"])
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["new-id"]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["new-id", "extra"]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["new-id"]))
        XCTAssertEqual(sequence.completedCycles, 0)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["new-id"]))
        XCTAssertEqual(sequence.completedCycles, 1)
    }

    func testResetAndRearmDiscardAnIncompleteDisconnect() {
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: ["external"])
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        sequence.reset()
        XCTAssertFalse(sequence.isArmed)
        XCTAssertEqual(sequence.completedCycles, 0)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
        sequence.arm(connectedExternalIDs: ["external"])
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
        XCTAssertEqual(sequence.completedCycles, 0)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
        XCTAssertEqual(sequence.completedCycles, 1)
    }

    func testArmingWithoutExternalDisplaysUsesFirstAttachOnlyAsAReference() {
        var sequence = ExternalDisplayRecoverySequence()
        sequence.arm(connectedExternalIDs: [])
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
        XCTAssertEqual(sequence.completedCycles, 0)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
        XCTAssertEqual(sequence.completedCycles, 1)
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertTrue(sequence.observe(connectedExternalIDs: ["external"]))
    }

    func testNonpositiveRequiredCycleCountStillRequiresARealCycle() {
        var sequence = ExternalDisplayRecoverySequence(requiredCycles: 0)
        sequence.arm(connectedExternalIDs: ["external"])
        XCTAssertFalse(sequence.observe(connectedExternalIDs: ["external"]))
        XCTAssertFalse(sequence.observe(connectedExternalIDs: []))
        XCTAssertTrue(sequence.observe(connectedExternalIDs: ["external"]))
        XCTAssertEqual(sequence.completedCycles, 1)
    }
}
