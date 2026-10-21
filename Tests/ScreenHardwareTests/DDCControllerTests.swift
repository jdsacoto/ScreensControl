import XCTest
@testable import ScreenHardware

/// Protocol-only tests. No display discovery or monitor writes are performed.
final class DDCControllerTests: XCTestCase {
    func testReadRequestUsesIOAVServiceGetVCPFraming() {
        XCTAssertEqual(DDCController.readRequest(code: 0x10), [0x82, 0x01, 0x10, 0xFD])
    }

    func testWriteRequestUsesBigEndianValueAndSourceAddressChecksum() {
        XCTAssertEqual(DDCController.writeRequest(code: 0x10, value: 50), [0x84, 0x03, 0x10, 0, 50, 0x9A])
        let packet = DDCController.writeRequest(code: 0x60, value: 0x1234)
        XCTAssertEqual(Array(packet[3...4]), [0x12, 0x34])
        XCTAssertEqual(packet.reduce(UInt8(0x6E ^ 0x51), ^), 0)
    }

    func testReplyParsesFullWidthMaximumAndCurrent() {
        let bytes = reply(code: 0x10, maximum: 0x0400, current: 0x0212)
        XCTAssertEqual(DDCController.parseReply(bytes, code: 0x10), DDCValue(current: 0x0212, maximum: 0x0400))
        // Some IOAVService transports return one trailing padding byte.
        XCTAssertEqual(DDCController.parseReply(bytes + [0], code: 0x10), DDCValue(current: 0x0212, maximum: 0x0400))
    }

    func testReplyRejectsUnsupportedVCPAndUnexpectedCode() {
        XCTAssertNil(DDCController.parseReply(reply(code: 0x10, result: 1), code: 0x10))
        XCTAssertNil(DDCController.parseReply(reply(code: 0x10), code: 0x12))
    }

    func testReplyRejectsTruncatedOrCorruptData() {
        XCTAssertNil(DDCController.parseReply([], code: 0x10))
        XCTAssertNil(DDCController.parseReply(Array(reply(code: 0x10).prefix(10)), code: 0x10))
        var bytes = reply(code: 0x10)
        bytes[9] ^= 1
        XCTAssertNil(DDCController.parseReply(bytes, code: 0x10))
    }

    func testReplyRejectsWrongSourceLengthOrOpcodeEvenWithValidChecksum() {
        for (index, value) in [(0, UInt8(0x6F)), (1, 0x87), (2, 0x03)] {
            var bytes = reply(code: 0x10)
            bytes[index] = value
            bytes[10] = bytes.prefix(10).reduce(UInt8(0x50), ^)
            XCTAssertNil(DDCController.parseReply(bytes, code: 0x10))
        }
    }

    func testInputAndPowerWritesDoNotDuplicateOrRequireReadback() {
        for code: UInt8 in [0x60, 0xD6] {
            XCTAssertEqual(DDCController.writeCycleCount(code: code), 1)
            XCTAssertFalse(DDCController.requiresReadback(code: code))
        }
        for code: UInt8 in [0x10, 0x12, 0x62] {
            XCTAssertEqual(DDCController.writeCycleCount(code: code), 2)
            XCTAssertTrue(DDCController.requiresReadback(code: code))
        }
    }

    func testReadbackRejectsStaleValuesAndInvalidRanges() {
        XCTAssertTrue(DDCController.matchesReadback(requested: 50, response: DDCValue(current: 50, maximum: 100)))
        XCTAssertTrue(DDCController.matchesReadback(requested: 50, response: DDCValue(current: 49, maximum: 100)))
        XCTAssertFalse(DDCController.matchesReadback(requested: 50, response: DDCValue(current: 40, maximum: 100)))
        XCTAssertFalse(DDCController.matchesReadback(requested: 50, response: DDCValue(current: 50, maximum: 0)))
        XCTAssertFalse(DDCController.matchesReadback(requested: 101, response: DDCValue(current: 100, maximum: 100)))
        XCTAssertFalse(DDCController.matchesReadback(requested: 100, response: DDCValue(current: 101, maximum: 100)))
    }

    func testIdentityDistinguishesOfflinePanelFromRecycledHandle() {
        XCTAssertEqual(DisplayIdentity.compare(expected: "panel-A", current: "panel-A"), .match)
        XCTAssertEqual(DisplayIdentity.compare(expected: "panel-A", current: nil), .offline)
        XCTAssertEqual(DisplayIdentity.compare(expected: "panel-A", current: "panel-B"), .replaced)
    }

    func testBrightnessConversionRejectsNonFiniteInputsAndHandlesBounds() {
        XCTAssertNil(DisplayHardware.rawBrightness(.nan, maximum: 100))
        XCTAssertNil(DisplayHardware.rawBrightness(.infinity, maximum: 100))
        XCTAssertNil(DisplayHardware.rawBrightness(0.5, maximum: 0))
        XCTAssertEqual(DisplayHardware.rawBrightness(-1, maximum: 100), 0)
        XCTAssertEqual(DisplayHardware.rawBrightness(2, maximum: 100), 100)
        XCTAssertEqual(DisplayHardware.rawBrightness(0.5, maximum: 65535), 32768)
    }

    private func reply(code: UInt8, result: UInt8 = 0, maximum: UInt16 = 100, current: UInt16 = 50) -> [UInt8] {
        let payload: [UInt8] = [0x6E, 0x88, 0x02, result, code, 0,
                                UInt8(maximum >> 8), UInt8(maximum & 0xFF),
                                UInt8(current >> 8), UInt8(current & 0xFF)]
        return payload + [payload.reduce(UInt8(0x50), ^)]
    }
}
