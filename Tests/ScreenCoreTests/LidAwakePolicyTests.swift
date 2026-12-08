import XCTest
import ScreenCore

final class LidAwakePolicyTests: XCTestCase {
    func testContinuesOnMainsAndOnAHealthyBattery() {
        XCTAssertNil(LidAwakePolicy.stopReason(power: .init(onBattery: false, percent: 5), thermal: .nominal))
        XCTAssertNil(LidAwakePolicy.stopReason(power: .init(onBattery: true, percent: 21), thermal: .fair))
        XCTAssertNil(LidAwakePolicy.stopReason(power: .init(onBattery: true, percent: nil), thermal: .nominal))
    }

    func testStopsOnLowBatteryAndOnHeat() {
        XCTAssertNotNil(LidAwakePolicy.stopReason(power: .init(onBattery: true, percent: 20), thermal: .nominal))
        XCTAssertNotNil(LidAwakePolicy.stopReason(power: .init(onBattery: true, percent: 3), thermal: .nominal))
        XCTAssertNotNil(LidAwakePolicy.stopReason(power: .init(onBattery: false, percent: 100), thermal: .serious))
        XCTAssertNotNil(LidAwakePolicy.stopReason(power: .init(onBattery: false, percent: nil), thermal: .critical))
    }

    func testReadsSleepDisabledFromPMSetOutput() {
        let on = "System-wide power settings:\n SleepDisabled\t\t1\nCurrently in use:\n standby 1\n"
        XCTAssertEqual(LidAwakePolicy.sleepDisabled(inPMSetOutput: on), true)
        XCTAssertEqual(LidAwakePolicy.sleepDisabled(inPMSetOutput: " SleepDisabled  0\n"), false)
        XCTAssertNil(LidAwakePolicy.sleepDisabled(inPMSetOutput: " sleep 1 (sleep prevented by x)\n"))
        XCTAssertNil(LidAwakePolicy.sleepDisabled(inPMSetOutput: " SleepDisabled yes\n"))
        XCTAssertNil(LidAwakePolicy.sleepDisabled(inPMSetOutput: ""))
    }

    func testHelperAlwaysRestoresSleepAndWatchesTheAppAndTheFlag() throws {
        let path = "/Users/a b/Library/Application Support/ScreensControl/lid-awake-321"
        let script = try XCTUnwrap(LidAwakePolicy.helperScript(pid: 321, flagPath: path))
        XCTAssertTrue(script.hasPrefix("trap '/usr/bin/pmset -a disablesleep 0' EXIT; /usr/bin/pmset -a disablesleep 1 || exit 1; "))
        XCTAssertTrue(script.contains("/bin/kill -0 321 "))
        XCTAssertTrue(script.contains("[ -e '\(path)' ]"))
        XCTAssertFalse(script.contains("\""))
        XCTAssertFalse(script.contains("\\"))
    }

    func testHelperRefusesPathsAndPIDsThatCouldEscapeTheCommand() {
        for path in ["relative/flag", "/tmp/a'b", "/tmp/a\"b", "/tmp/a$b", "/tmp/a;b", "/tmp/a`b", "/tmp/a\\b",
                     "/tmp/../etc/x", "/tmp/a\nb", "/tmp/ñ", "/" + String(repeating: "a", count: 600)] {
            XCTAssertNil(LidAwakePolicy.helperScript(pid: 321, flagPath: path))
        }
        XCTAssertNil(LidAwakePolicy.helperScript(pid: 0, flagPath: "/tmp/flag"))
        XCTAssertNil(LidAwakePolicy.helperScript(pid: 1, flagPath: "/tmp/flag"))
        XCTAssertNil(LidAwakePolicy.helperScript(pid: -5, flagPath: "/tmp/flag"))
    }
}
