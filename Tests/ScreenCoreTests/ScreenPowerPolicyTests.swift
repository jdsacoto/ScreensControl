import XCTest
@testable import ScreenCore

final class ScreenPowerPolicyTests: XCTestCase {
    func testTurningOffTheLastVisibleDisplayProvidesEmergencyRecovery() {
        XCTAssertEqual(ScreenPowerPolicy.recoveryTimeout(remainingVisibleDisplays: 0), 60)
        XCTAssertEqual(ScreenPowerPolicy.emergencyRecoverySeconds, 60)
    }

    func testAnotherVisibleDisplayAllowsPersistentOffUntilUserRestoresIt() {
        XCTAssertNil(ScreenPowerPolicy.recoveryTimeout(remainingVisibleDisplays: 1))
        XCTAssertNil(ScreenPowerPolicy.recoveryTimeout(remainingVisibleDisplays: 2))
    }

    func testInvalidNegativeCountsRemainRecoverableAndLargeCountsDoNotOverflow() {
        XCTAssertEqual(ScreenPowerPolicy.recoveryTimeout(remainingVisibleDisplays: -1), 60)
        XCTAssertEqual(ScreenPowerPolicy.recoveryTimeout(remainingVisibleDisplays: .min), 60)
        XCTAssertNil(ScreenPowerPolicy.recoveryTimeout(remainingVisibleDisplays: .max))
    }
}
