import CoreGraphics
import XCTest
@testable import ScreenCore

final class DisconnectTrialNoticeTests: XCTestCase {
    private typealias Notice = DisconnectTrialNotice
    private let external = Notice.Screen(id: 2, isBuiltIn: false,
                                         visibleFrame: CGRect(x: -1600, y: -240, width: 1600, height: 900),
                                         isMain: false)
    private let builtInMain = Notice.Screen(id: 1, isBuiltIn: true,
                                            visibleFrame: CGRect(x: 0, y: 30, width: 1440, height: 850),
                                            isMain: true)

    func testNoTrialHidesNoticeEvenWithExternalScreen() {
        XCTAssertNil(Notice.presentation(disconnectTrialSeconds: nil, screens: [external]))
    }

    func testNoticeIsCenteredInUpperThirdOfExternalVisibleFrame() {
        let notice = Notice.presentation(disconnectTrialSeconds: 15, screens: [external])
        XCTAssertEqual(notice?.screenID, external.id)
        let area = external.visibleFrame
        // Its global origin includes the monitor offset and excludes the Dock and menu bar.
        XCTAssertTrue(notice.map { area.contains($0.frame) } == true)
        XCTAssertEqual(notice?.frame.midX, area.midX)
        XCTAssertEqual(notice?.frame.midY, area.maxY - area.height / 6)
    }

    func testExternalWinsOverBuiltInMainScreen() {
        let notice = Notice.presentation(disconnectTrialSeconds: 10, screens: [builtInMain, external])
        XCTAssertEqual(notice?.screenID, external.id)
    }

    func testMainExternalWinsOverFirstExternal() {
        let main = Notice.Screen(id: 3, isBuiltIn: false, visibleFrame: builtInMain.visibleFrame, isMain: true)
        let notice = Notice.presentation(disconnectTrialSeconds: 8, screens: [external, main])
        XCTAssertEqual(notice?.screenID, main.id)
        XCTAssertTrue(notice.map { main.visibleFrame.contains($0.frame) } == true)
    }

    func testNoExternalScreenHidesNoticeDuringTrial() {
        XCTAssertNil(Notice.presentation(disconnectTrialSeconds: 15, screens: [builtInMain]))
        XCTAssertNil(Notice.presentation(disconnectTrialSeconds: 15, screens: []))
    }

    func testTextIncludesRemainingSecondsThroughZero() {
        for (seconds, expected) in [(15, "Se reconectará en 15 s"), (1, "Se reconectará en 1 s"),
                                    (0, "Se reconectará en 0 s")] {
            let notice = Notice.presentation(disconnectTrialSeconds: seconds, screens: [external])
            XCTAssertEqual(notice?.countdownText, expected)
        }
    }

    func testNoticeFitsSmallVisibleFrameAndSkipsEmptyScreen() {
        let empty = Notice.Screen(id: 3, isBuiltIn: false, visibleFrame: .zero, isMain: true)
        let small = Notice.Screen(id: 4, isBuiltIn: false,
                                  visibleFrame: CGRect(x: 912, y: -95, width: 300, height: 110),
                                  isMain: false)
        let notice = Notice.presentation(disconnectTrialSeconds: 1, screens: [empty, small])
        XCTAssertEqual(notice?.screenID, small.id)
        XCTAssertEqual(notice?.frame, small.visibleFrame)
    }

    func testBuiltInCanShowTheNoticeOnlyWhenAnExternalMonitorIsTheOneDisconnected() {
        let panel = DisconnectTrialNotice.Screen(id: 1, isBuiltIn: true,
            visibleFrame: CGRect(x: 0, y: 0, width: 1728, height: 1080), isMain: true)
        XCTAssertNil(DisconnectTrialNotice.presentation(disconnectTrialSeconds: 15, screens: [panel]))
        let notice = DisconnectTrialNotice.presentation(disconnectTrialSeconds: 15, screens: [panel], allowBuiltIn: true)
        XCTAssertEqual(notice?.screenID, 1)
        XCTAssertEqual(notice?.countdownText, "Se reconectará en 15 s")
    }
}
