import XCTest
@testable import ScreenHardware

/// Injected operations and harmless OS child programs only; no display discovery
/// or hardware writes are performed by any test in this file.
final class DDCWorkerTests: XCTestCase {
    private let identity = "BA059A5D-866D-427D-984D-7BEEA0479844"

    func testValidWorkerRequestUsesMatchingIdentityAndBoundedReply() throws {
        let request = DDCWorkerRequest(operation: .read, displayID: 42, identity: identity, code: 0x10)
        var calls = 0
        let output = DDCWorker.handle(try JSONEncoder().encode(request), identity: { id in
            XCTAssertEqual(id, 42)
            return self.identity
        }, perform: { received in
            calls += 1
            XCTAssertEqual(received, request)
            return DDCWorkerReply(request: received, success: true, value: DDCValue(current: 50, maximum: 100))
        })
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(output != nil)
        if let output {
            let reply = try JSONDecoder().decode(DDCWorkerReply.self, from: output)
            XCTAssertTrue(reply.isValid(for: request))
            XCTAssertEqual(reply.value, DDCValue(current: 50, maximum: 100))
            XCTAssertLessThan(output.count, DDCWorker.maximumMessageBytes)
        }
    }

    func testMalformedOversizedAndDisallowedRequestsNeverReachHardware() throws {
        var input = [Data("not json".utf8), Data(repeating: 0x20, count: DDCWorker.maximumMessageBytes + 1)]
        for request in [
            DDCWorkerRequest(operation: .read, displayID: 42, identity: "not-a-uuid", code: 0x10),
            DDCWorkerRequest(operation: .read, displayID: 42, identity: identity, code: 0xFF),
            DDCWorkerRequest(operation: .read, displayID: 42, identity: identity, code: 0x10, value: 1),
            DDCWorkerRequest(operation: .write, displayID: 42, identity: identity, code: 0x10),
            DDCWorkerRequest(operation: .write, displayID: 42, identity: identity, code: 0xD6, value: 255),
            DDCWorkerRequest(operation: .supports, displayID: 42, identity: identity, code: 0x10)
        ] { input.append(try JSONEncoder().encode(request)) }
        var identityCalls = 0
        var hardwareCalls = 0
        for data in input {
            XCTAssertNil(DDCWorker.handle(data, identity: { _ in
                identityCalls += 1; return self.identity
            }, perform: { request in
                hardwareCalls += 1
                return DDCWorkerReply(request: request, success: true)
            }))
        }
        XCTAssertEqual(identityCalls, 0)
        XCTAssertEqual(hardwareCalls, 0)
    }

    func testReplacedOrOfflineDisplayNeverReachesHardware() throws {
        let request = DDCWorkerRequest(operation: .write, displayID: 42, identity: identity, code: 0x10, value: 50)
        let input = try JSONEncoder().encode(request)
        var calls = 0
        for current in [nil, "D951D0D1-0BAF-4549-AC46-582386777454"] {
            XCTAssertNil(DDCWorker.handle(input, identity: { _ in current }, perform: { received in
                calls += 1
                return DDCWorkerReply(request: received, success: true)
            }))
        }
        XCTAssertEqual(calls, 0)
    }

    func testUnknownProtocolVersionAndOperationNeverReachHardware() throws {
        let request = DDCWorkerRequest(operation: .read, displayID: 42, identity: identity, code: 0x10)
        let encoded = try JSONEncoder().encode(request)
        guard let fields = try JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
            XCTAssertTrue(false); return
        }
        var calls = 0
        for (key, value) in [("version", 2 as Any), ("operation", "execute" as Any)] {
            var changed = fields
            changed[key] = value
            let input = try JSONSerialization.data(withJSONObject: changed)
            XCTAssertNil(DDCWorker.handle(input, identity: { _ in calls += 1; return self.identity }, perform: { received in
                calls += 1
                return DDCWorkerReply(request: received, success: true)
            }))
        }
        XCTAssertEqual(calls, 0)
    }

    func testWorkerRejectsReplyForDifferentRequestAndInvalidReplyShape() throws {
        let request = DDCWorkerRequest(operation: .read, displayID: 42, identity: identity, code: 0x10)
        let different = DDCWorkerRequest(operation: .read, displayID: 42, identity: identity, code: 0x10)
        let input = try JSONEncoder().encode(request)
        XCTAssertNil(DDCWorker.handle(input, identity: { _ in self.identity }, perform: { _ in
            DDCWorkerReply(request: different, success: true, value: DDCValue(current: 50, maximum: 100))
        }))
        XCTAssertNil(DDCWorker.handle(input, identity: { _ in self.identity }, perform: { received in
            DDCWorkerReply(request: received, success: true)
        }))
    }

    func testClientAcceptsOnlyReplyForItsOwnRequest() {
        var calls = 0
        let client = DDCWorkerClient(runner: { input, timeout in
            calls += 1
            XCTAssertEqual(timeout, 1.5)
            guard let request = try? JSONDecoder().decode(DDCWorkerRequest.self, from: input) else { return .failed }
            XCTAssertEqual(request.identity, self.identity)
            XCTAssertEqual(request.code, 0x10)
            let reply = DDCWorkerReply(request: request, success: true, value: DDCValue(current: 25, maximum: 100))
            guard let output = try? JSONEncoder().encode(reply) else { return .failed }
            return .completed(output, status: 0)
        })
        let reply = client.request(.read, displayID: 42, identity: identity, code: 0x10)
        XCTAssertEqual(reply?.value, DDCValue(current: 25, maximum: 100))
        XCTAssertEqual(calls, 1)
    }

    func testClientCircuitBreakerBoundsRepeatedFailedProbesAndRearms() {
        let results: [DDCWorkerRunResult] = [.timedOut, .invalidOutput, .failed,
            .completed(Data("not json".utf8), status: 0), .completed(Data(), status: 1),
            .completed(Data(repeating: 0x20, count: DDCWorker.maximumMessageBytes + 1), status: 0)]
        for result in results {
            var time: TimeInterval = 100
            var calls = 0
            let client = DDCWorkerClient(now: { time }, runner: { _, _ in calls += 1; return result })
            for code: UInt8 in [0x10, 0x12, 0x62, 0x60, 0xD6] {
                XCTAssertNil(client.request(.read, displayID: 42, identity: identity, code: code))
            }
            XCTAssertEqual(calls, 1)
            time = 104.9
            XCTAssertNil(client.request(.supports, displayID: 42, identity: identity))
            XCTAssertEqual(calls, 1)
            time = 105
            XCTAssertNil(client.request(.supports, displayID: 42, identity: identity))
            XCTAssertEqual(calls, 2)
        }
    }

    func testUnsupportedControlDoesNotPreventOtherControls() {
        var calls = 0
        let client = DDCWorkerClient(runner: { input, _ in
            calls += 1
            guard let request = try? JSONDecoder().decode(DDCWorkerRequest.self, from: input),
                  let output = try? JSONEncoder().encode(DDCWorkerReply(request: request, success: false)) else { return .failed }
            return .completed(output, status: 0)
        })
        XCTAssertEqual(client.request(.read, displayID: 42, identity: identity, code: 0x10)?.success, false)
        XCTAssertEqual(client.request(.read, displayID: 42, identity: identity, code: 0x12)?.success, false)
        XCTAssertEqual(calls, 2)
    }

    func testClientRejectsInvalidArgumentsBeforeStartingChild() {
        var calls = 0
        let client = DDCWorkerClient(runner: { _, _ in calls += 1; return .failed })
        XCTAssertNil(client.request(.read, displayID: 42, identity: identity, code: 0xFF))
        XCTAssertNil(client.request(.write, displayID: 42, identity: identity, code: 0xD6, value: 255))
        XCTAssertNil(client.request(.supports, displayID: 42, identity: "other"))
        XCTAssertEqual(calls, 0)
    }

    func testClientRejectsUnrelatedValidJSONReply() {
        let unrelated = DDCWorkerRequest(operation: .supports, displayID: 42, identity: identity)
        let client = DDCWorkerClient(runner: { _, _ in
            guard let data = try? JSONEncoder().encode(DDCWorkerReply(request: unrelated, success: true)) else { return .failed }
            return .completed(data, status: 0)
        })
        XCTAssertNil(client.request(.supports, displayID: 42, identity: identity))
    }

    func testProcessDeadlineReturnsBeforeSleepingChildWouldFinish() {
        let runner = DDCWorkerProcessRunner(executableURL: URL(fileURLWithPath: "/bin/sleep"), arguments: ["2"])
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(runner.run(Data(), timeout: 0.1), .timedOut)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 1)
    }

    func testProcessCapturesInvalidProtocolOutputWithoutTouchingDisplays() {
        let runner = DDCWorkerProcessRunner(executableURL: URL(fileURLWithPath: "/usr/bin/printf"), arguments: ["%s", "not json"])
        XCTAssertEqual(runner.run(Data(), timeout: 1), .completed(Data("not json".utf8), status: 0))
    }

    func testProcessRejectsOutputBeyondProtocolBound() {
        let runner = DDCWorkerProcessRunner(executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
                                            arguments: ["%s", String(repeating: "x", count: DDCWorker.maximumMessageBytes + 1)])
        XCTAssertEqual(runner.run(Data(), timeout: 1), .invalidOutput)
    }
}
