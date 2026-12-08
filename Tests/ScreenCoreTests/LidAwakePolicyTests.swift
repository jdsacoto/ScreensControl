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

    func testTimeoutMessageNamesTheTimeoutAndTellsWhatToDo() {
        XCTAssertEqual(LidAwakePolicy.confirmationTimeout, 120)
        let message = LidAwakePolicy.timeoutMessage
        XCTAssertTrue(message.contains("2 minutos"))
        XCTAssertTrue(message.contains("contraseña"))
        XCTAssertTrue(message.contains("vuelve a encender el switch"))
        XCTAssertFalse(message.contains("no confirmó"))
    }

    func testReadsTheAppPIDOnlyFromFlagNames() {
        XCTAssertEqual(LidAwakePolicy.flagName(pid: 19619), "lid-awake-19619")
        XCTAssertEqual(LidAwakePolicy.flagPID(fileName: "lid-awake-19619"), 19619)
        XCTAssertEqual(LidAwakePolicy.flagPID(fileName: LidAwakePolicy.flagName(pid: Int32.max)), Int32.max)
        for name in ["lid-awake-", "lid-awake-0", "lid-awake-1", "lid-awake--5", "lid-awake-+5", "lid-awake-12a",
                     "lid-awake-12 ", "lid-awake-99999999999", "lid-awake-2147483648", "lid-awake-١٢", "lid-awake-１２",
                     "Lid-awake-12", "x-lid-awake-12", "lid-awake-12.tmp", "lid-awake-12/x", "otro-12", ""] {
            XCTAssertNil(LidAwakePolicy.flagPID(fileName: name))
        }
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
