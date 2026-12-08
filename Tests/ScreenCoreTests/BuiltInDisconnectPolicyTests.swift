import XCTest
@testable import ScreenCore

final class BuiltInDisconnectPolicyTests: XCTestCase {
    private typealias Policy = BuiltInDisconnectPolicy
    private let visible = Policy.External(online: true, active: true, blackedOut: false, suspended: false)

    func testOnlyTheMeasuredUnknownVendorIdentifiesANonBuiltInPlaceholder() {
        XCTAssertEqual(DisplayKind(isBuiltIn: false, vendor: 0x756E6B6E), .placeholder)
        XCTAssertEqual(DisplayKind(isBuiltIn: false, vendor: 19501), .external)
        XCTAssertEqual(DisplayKind(isBuiltIn: false, vendor: 0), .external)
        XCTAssertEqual(DisplayKind(isBuiltIn: true, vendor: 1552), .builtIn)
        XCTAssertEqual(DisplayKind(isBuiltIn: true, vendor: 0x756E6B6E), .builtIn)
    }

    private func reason(_ externals: [Policy.External], isBuiltIn: Bool = true, isAvailable: Bool = true,
                        asleep: Bool = false, blocked: Bool = false, pending: Bool = false,
                        closing: Bool = false) -> String? {
        Policy.blockedReason(isBuiltIn: isBuiltIn, isAvailable: isAvailable, externals: externals,
                             displaysAsleep: asleep, controlsBlocked: blocked,
                             recoveryPending: pending, shuttingDown: closing)
    }

    func testOnlyTheBuiltInPanelIsEligibleAndRequiresAvailableAPI() {
        XCTAssertTrue(reason([visible], isBuiltIn: false) != nil)
        XCTAssertTrue(reason([visible], isAvailable: false) != nil)
        XCTAssertNil(reason([visible]))
    }

    func testRequiresOneExternalThatMeetsAllVisibilityConditions() {
        let unusable = [Policy.External(online: false, active: true, blackedOut: false, suspended: false),
                        .init(online: true, active: false, blackedOut: false, suspended: false),
                        .init(online: true, active: true, blackedOut: true, suspended: false),
                        .init(online: true, active: true, blackedOut: false, suspended: true)]
        XCTAssertTrue(reason([]) != nil)
        for external in unusable { XCTAssertTrue(reason([external]) != nil) }
        XCTAssertTrue(reason(unusable) != nil)
        XCTAssertNil(reason(unusable + [visible]))
        XCTAssertTrue(reason([visible], asleep: true) != nil)
    }

    func testBlockedControlsPendingRecoveryAndShutdownEachPreventDisconnect() {
        XCTAssertTrue(reason([visible], blocked: true) != nil)
        XCTAssertTrue(reason([visible], pending: true) != nil)
        XCTAssertTrue(reason([visible], closing: true) != nil)
    }

    func testExternalRemovalAndWakeWithoutExternalRequireReconnect() {
        for event: Policy.Event in [.topologyChange, .wake] {
            XCTAssertTrue(Policy.requiresReconnect(event, hasMarker: true, hasOnlineExternal: false))
            XCTAssertFalse(Policy.requiresReconnect(event, hasMarker: true, hasOnlineExternal: true))
            XCTAssertFalse(Policy.requiresReconnect(event, hasMarker: false, hasOnlineExternal: false))
        }
    }

    func testStartupEmergencyRestoreAndShutdownRecoverEvenWithAnExternal() {
        for event: Policy.Event in [.startup, .emergency, .restore, .shutdown] {
            XCTAssertTrue(Policy.requiresReconnect(event, hasMarker: true, hasOnlineExternal: true))
            XCTAssertTrue(Policy.requiresReconnect(event, hasMarker: true, hasOnlineExternal: false))
            XCTAssertFalse(Policy.requiresReconnect(event, hasMarker: false, hasOnlineExternal: true))
        }
    }

    func testUnconfirmedTrialRequestsReconnectAtFifteenSeconds() {
        var time: TimeInterval = 10
        var requests = 0
        var trial = BuiltInDisconnectTrial { time }
        trial.begin()
        XCTAssertEqual(trial.secondsRemaining, 15)
        time = 24.99
        trial.begin() // a duplicate notification cannot extend the trial
        XCTAssertEqual(trial.secondsRemaining, 1)
        trial.reconnectIfExpired { requests += 1 }
        XCTAssertEqual(requests, 0)
        time = 25
        trial.confirm() // too late, even if the timer tick has yet to run
        trial.reconnectIfExpired { requests += 1 }
        XCTAssertEqual(requests, 1)
        XCTAssertEqual(trial.secondsRemaining, 0)
        trial.end()
        trial.reconnectIfExpired { requests += 1 }
        XCTAssertEqual(requests, 1)
    }

    func testKeepingTrialSuppressesTimeoutAndNextTrialOnlyInThisSession() {
        var time: TimeInterval = 0
        var requests = 0
        var trial = BuiltInDisconnectTrial { time }
        trial.begin()
        time = 14.99
        trial.confirm()
        time = 50
        trial.reconnectIfExpired { requests += 1 }
        XCTAssertNil(trial.secondsRemaining)
        trial.end()
        trial.begin()
        time = 80
        trial.reconnectIfExpired { requests += 1 }
        XCTAssertNil(trial.secondsRemaining)
        XCTAssertEqual(requests, 0)

        var nextSession = BuiltInDisconnectTrial { time }
        nextSession.begin()
        XCTAssertEqual(nextSession.secondsRemaining, 15)
    }

    func testReconnectingEarlyDoesNotConfirmLaterDisconnects() {
        var time: TimeInterval = 1
        var trial = BuiltInDisconnectTrial { time }
        trial.begin()
        time = 5
        trial.end()
        trial.confirm()
        trial.begin()
        XCTAssertEqual(trial.secondsRemaining, 15)
    }

    func testExternalMonitorNeedsAnotherVisibleDisplayAndUnblockedControls() {
        let visible = BuiltInDisconnectPolicy.External(online: true, active: true, blackedOut: false, suspended: false)
        let black = BuiltInDisconnectPolicy.External(online: true, active: true, blackedOut: true, suspended: false)
        func reason(external: Bool = true, available: Bool = true, remaining: [BuiltInDisconnectPolicy.External] = [visible],
                    asleep: Bool = false, blocked: Bool = false, recovery: Bool = false, closing: Bool = false) -> String? {
            BuiltInDisconnectPolicy.externalBlockedReason(isExternal: external, isAvailable: available, remaining: remaining,
                displaysAsleep: asleep, controlsBlocked: blocked, recoveryPending: recovery, shuttingDown: closing)
        }
        XCTAssertNil(reason())
        XCTAssertNotNil(reason(external: false))
        XCTAssertNotNil(reason(available: false))
        XCTAssertNotNil(reason(remaining: []))
        XCTAssertNotNil(reason(remaining: [black]))
        XCTAssertNotNil(reason(asleep: true))
        XCTAssertNotNil(reason(blocked: true))
        XCTAssertNotNil(reason(recovery: true))
        XCTAssertNotNil(reason(closing: true))
    }
}
