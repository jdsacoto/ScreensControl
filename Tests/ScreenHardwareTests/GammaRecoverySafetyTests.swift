import XCTest
import ScreenCore
@testable import ScreenHardware

final class GammaRecoverySafetyTests: XCTestCase {
    func testGlobalColorResetRequiresOnlineDisplaysWithoutPlaceholders() {
        var online: [DisplayKind]?
        var resets = 0
        let gamma = GammaController(onlineKinds: { online }, restoreColorSync: { resets += 1 })
        for kinds: [DisplayKind]? in [nil, [], [.placeholder], [.external, .placeholder]] {
            online = kinds
            XCTAssertFalse(gamma.resetToSystemProfile())
        }
        XCTAssertEqual(resets, 0)
        online = [.builtIn, .external]
        XCTAssertTrue(gamma.resetToSystemProfile())
        XCTAssertEqual(resets, 1)
    }

    func testSafeOriginalRequiresFiniteVisibleChannels() {
        XCTAssertTrue(GammaController.isSafeOriginal(red: [0, 0.5, 1], green: [0, 0.4, 0.8], blue: [0, 0.3, 0.6]))
        XCTAssertFalse(GammaController.isSafeOriginal(red: [0, 0], green: [0, 0], blue: [0, 0]))
        XCTAssertFalse(GammaController.isSafeOriginal(red: [0, 1], green: [0, 1], blue: [0, 0]))
        XCTAssertFalse(GammaController.isSafeOriginal(red: [0, 0.05], green: [0, 0.05], blue: [0, 0.05]))
        XCTAssertFalse(GammaController.isSafeOriginal(red: [0, .nan], green: [0, 1], blue: [0, 1]))
        XCTAssertFalse(GammaController.isSafeOriginal(red: [0, 2], green: [0, 1], blue: [0, 1]))
        XCTAssertFalse(GammaController.isSafeOriginal(red: [0], green: [0, 1], blue: [0, 1]))
    }

    func testRecoveryRoutesFollowUUIDAcrossChangedDisplayHandles() {
        let first = "2E78B693-1056-4A6A-9168-0412B5D2156F"
        let other = "448AA6AF-CB60-4142-8934-016D52DA5489"
        let before = DisplayHardware.uniqueRecoveryRoutes([(7, first)])
        let after = DisplayHardware.uniqueRecoveryRoutes([(7, other), (81, first)])
        XCTAssertEqual(before[first], 7)
        XCTAssertEqual(after[first], 81)
        XCTAssertEqual(after[other], 7)
    }

    func testRecoveryRoutesRejectAmbiguousAndMalformedDisplayIdentities() {
        let first = "2E78B693-1056-4A6A-9168-0412B5D2156F"
        let routes = DisplayHardware.uniqueRecoveryRoutes([(7, first), (81, first), (9, "display-9")])
        XCTAssertTrue(routes.isEmpty)
    }
}
