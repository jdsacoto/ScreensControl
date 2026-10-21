import XCTest
@testable import ScreenCore

final class BrightnessMediaKeyEventTests: XCTestCase {
    func testBrightnessUpHasDistinctDownAndUpEvents() {
        XCTAssertEqual(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0002_0A00), .down(isRepeat: false))
        XCTAssertEqual(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0002_0B00), .up)
    }

    func testRepeatBitIsPreservedOnlyForDownEvents() {
        XCTAssertEqual(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0002_0A01), .down(isRepeat: true))
        XCTAssertEqual(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0002_0B01), .up)
    }

    func testVolumeAndOtherMediaKeysCannotTriggerBrightnessRecovery() {
        for key in [0, 1, 7, 16, 0xFFFF] {
            XCTAssertNil(BrightnessMediaKeyEvent.decode(subtype: 8, data1: (key << 16) | 0x0A00))
            XCTAssertNil(BrightnessMediaKeyEvent.decode(subtype: 8, data1: (key << 16) | 0x0B00))
        }
    }

    func testBrightnessDownCannotBeConfusedWithBrightnessUp() {
        XCTAssertNil(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0003_0A00))
        XCTAssertNil(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0003_0A01))
        XCTAssertNil(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0003_0B00))
    }

    func testOtherSystemEventSubtypesAreIgnoredDespiteMatchingPayload() {
        let subtypes: [Int16] = [-1, 0, 1, 7, 9, .max]
        for subtype in subtypes {
            XCTAssertNil(BrightnessMediaKeyEvent.decode(subtype: subtype, data1: 0x0002_0A00))
        }
    }

    func testOnlyExplicitDownAndUpStatesAreAccepted() {
        for state in [0x00, 0x01, 0x09, 0x0C, 0xFF] {
            XCTAssertNil(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0002_0000 | (state << 8)))
        }
    }

    func testSignedOrOversizedIntegersDecodeOnlyTheirLow32Bits() {
        let signExtended = Int(truncatingIfNeeded: UInt64(0xFFFF_FFFF_0002_0A01))
        let oversized = Int(truncatingIfNeeded: UInt64(0x0000_1234_0002_0B00))
        XCTAssertTrue(signExtended < 0)
        XCTAssertEqual(BrightnessMediaKeyEvent.decode(subtype: 8, data1: signExtended), .down(isRepeat: true))
        XCTAssertEqual(BrightnessMediaKeyEvent.decode(subtype: 8, data1: oversized), .up)
        XCTAssertNil(BrightnessMediaKeyEvent.decode(subtype: 8, data1: -1))
    }

    func testOtherLowFlagBitsAreNotMisinterpretedAsAutorepeat() {
        XCTAssertEqual(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0002_0A02), .down(isRepeat: false))
        XCTAssertEqual(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0002_0AFE), .down(isRepeat: false))
        XCTAssertEqual(BrightnessMediaKeyEvent.decode(subtype: 8, data1: 0x0002_0AFF), .down(isRepeat: true))
    }
}
