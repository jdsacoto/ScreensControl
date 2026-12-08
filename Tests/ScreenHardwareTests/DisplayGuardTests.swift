import XCTest
@testable import ScreenHardware

final class DisplayGuardTests: XCTestCase {
    private let identity = UUID()
    private var arguments: [String] { ["--display-guard", "42", identity.uuidString] }

    /// Closing the simulated parent's actual pipe produces the same EOF as
    /// process death. All hardware operations are closures supplied by the test.
    private func run(_ arguments: [String], command: UInt8? = nil, canArm: (UInt32, UUID, Bool) -> Bool,
                     recover: (UInt32, UUID, Bool) -> Bool) throws -> (status: Int32, reply: Data) {
        let input = Pipe(), output = Pipe()
        if let command { try input.fileHandleForWriting.write(contentsOf: Data([command])) }
        try input.fileHandleForWriting.close()
        let status = DisplayGuard.run(arguments: arguments, input: input.fileHandleForReading,
                                      output: output.fileHandleForWriting, canArm: canArm, recover: recover)
        try output.fileHandleForWriting.close()
        return (status, try output.fileHandleForReading.readToEnd() ?? Data())
    }

    func testParentDeathReconnectsRememberedDisplayExactlyOnce() throws {
        var recovered: [UInt32] = []
        let result = try run(arguments, canArm: { id, uuid, builtIn in id == 42 && uuid == self.identity && builtIn },
                             recover: { id, uuid, _ in
                                 XCTAssertEqual(uuid, self.identity)
                                 recovered.append(id)
                                 return true
                             })
        XCTAssertEqual(result.reply, Data("R".utf8))
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(recovered, [42])
    }

    func testFourthArgumentSelectsAnExternalMonitorAndNothingElseIsAccepted() throws {
        var seen: [Bool] = []
        let external = try run(arguments + ["external"], canArm: { _, _, builtIn in seen.append(builtIn); return true },
                               recover: { id, uuid, builtIn in
                                   XCTAssertEqual(id, 42)
                                   XCTAssertEqual(uuid, self.identity)
                                   seen.append(builtIn)
                                   return true
                               })
        XCTAssertEqual(external.status, 0)
        XCTAssertEqual(seen, [false, false])
        let invalid = try run(arguments + ["builtin"], canArm: { _, _, _ in seen.append(true); return true },
                              recover: { _, _, _ in true })
        XCTAssertEqual(invalid.status, 64)
        XCTAssertEqual(seen, [false, false])
    }

    func testCleanStopReturnsWithoutReconnecting() throws {
        var calls = 0
        let result = try run(arguments, command: 0x51, canArm: { _, _, _ in true },
                             recover: { _, _, _ in calls += 1; return true })
        XCTAssertEqual(result.reply, Data("R".utf8))
        XCTAssertEqual(result.status, 0)
        XCTAssertEqual(calls, 0)
    }

    func testInvalidArgumentsExitBeforeBackendAccessOrAcknowledgment() throws {
        let uuid = identity.uuidString
        var calls = 0
        for invalid in [[], ["--display-guard"], ["--display-guard", "42"],
                        ["--display-guard", "42", uuid, "extra"], ["--other", "42", uuid],
                        ["--display-guard", "42", "not-a-uuid"]] +
            ["0", "+42", "-1", "042", "4 2", "4294967296"].map({ ["--display-guard", $0, uuid] }) {
            let result = try run(invalid, canArm: { _, _, _ in calls += 1; return true },
                                 recover: { _, _, _ in calls += 1; return true })
            XCTAssertEqual(result.status, 64)
            XCTAssertTrue(result.reply.isEmpty)
        }
        XCTAssertEqual(calls, 0)
    }

    func testUnavailableOrReplacedTargetNeverArmsAndNeverRecovers() throws {
        var calls = 0
        let result = try run(arguments, canArm: { _, _, _ in false },
                             recover: { _, _, _ in calls += 1; return true })
        XCTAssertEqual(result.status, 69)
        XCTAssertTrue(result.reply.isEmpty)
        XCTAssertEqual(calls, 0)
    }

    func testGuardReportsFailedRecoveryAfterEOF() throws {
        let result = try run(arguments, canArm: { _, _, _ in true }, recover: { _, _, _ in false })
        XCTAssertEqual(result.reply, Data("R".utf8))
        XCTAssertEqual(result.status, 74)
    }

    func testSuccessfulSpawnWithoutAcknowledgmentCannotAuthorizeDisconnect() {
        let child = DisplayGuardProcess(executableURL: URL(fileURLWithPath: "/usr/bin/true"))
        XCTAssertFalse(child.start(displayID: 42, identity: identity))
        XCTAssertFalse(child.isRunning)
    }

    func testParentSendsExplicitStopBeforeEOFToReadyDummyProcess() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("dummy-guard")
        let observed = directory.appendingPathComponent("received")
        let dummy = """
        #!/usr/bin/python3
        import os, sys
        if sys.argv[1:] != ["--display-guard", "42", "\(identity.uuidString)"]:
            sys.exit(64)
        os.write(1, b"R")
        command = sys.stdin.buffer.read()
        open(__file__ + ".tmp", "wb").write(command)
        os.replace(__file__ + ".tmp", os.path.join(os.path.dirname(__file__), "received"))
        """
        try Data(dummy.utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let child = DisplayGuardProcess(executableURL: executable)
        XCTAssertTrue(child.start(displayID: 42, identity: identity))
        XCTAssertTrue(child.isRunning)
        child.stop()
        let deadline = ProcessInfo.processInfo.systemUptime + 2
        while !FileManager.default.fileExists(atPath: observed.path), ProcessInfo.processInfo.systemUptime < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        let received = try Data(contentsOf: observed)
        XCTAssertEqual(received, Data("Q".utf8))
    }
}
