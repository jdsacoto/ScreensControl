import XCTest
@testable import ScreenCore

final class RecoveryJournalTests: XCTestCase {
    private let displayID = UUID(uuidString: "2E78B693-1056-4A6A-9168-0412B5D2156F")!

    func testJournalRoundTripKeepsOnlyWhitelistedOriginals() throws {
        let snapshot = RecoveryDisplaySnapshot(identity: displayID,
            brightness: RecoveryBrightnessSnapshot(kind: .ddc, value: 0.35),
            vcps: [RecoveryVCPSnapshot(code: 0x12, value: 60, maximum: 100)], gammaModified: true)
        let document = RecoveryJournalDocument(displays: [snapshot])
        let data = try document.encoded()
        let decoded = try RecoveryJournalDocument.decode(data)
        XCTAssertEqual(decoded, document)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("red"))
        XCTAssertFalse(text.contains("file:"))
        XCTAssertFalse(text.contains("keyEvent"))
    }

    func testJournalRejectsUnknownSchemaAndURLs() throws {
        let document = RecoveryJournalDocument(displays: [RecoveryDisplaySnapshot(identity: displayID, gammaModified: true)])
        var object = try JSONSerialization.jsonObject(with: document.encoded()) as! [String: Any]
        object["url"] = "file:///private/tmp/replay"
        XCTAssertTrue(rejects { _ = try RecoveryJournalDocument.decode(JSONSerialization.data(withJSONObject: object)) })
        object.removeValue(forKey: "url")
        var displays = object["displays"] as! [[String: Any]]
        displays[0]["command"] = "/usr/bin/pmset"
        object["displays"] = displays
        XCTAssertTrue(rejects { _ = try RecoveryJournalDocument.decode(JSONSerialization.data(withJSONObject: object)) })
    }

    func testJournalRejectsVersionAndMalformedIdentity() throws {
        var document = RecoveryJournalDocument(displays: [RecoveryDisplaySnapshot(identity: displayID, gammaModified: true)])
        document.version = 2
        XCTAssertTrue(rejects { _ = try document.encoded() })
        var object = try JSONSerialization.jsonObject(with: RecoveryJournalDocument(displays: document.displays).encoded()) as! [String: Any]
        var displays = object["displays"] as! [[String: Any]]
        for identity in ["external-1", displayID.uuidString.lowercased(), "../other-display"] {
            displays[0]["identity"] = identity
            object["displays"] = displays
            XCTAssertTrue(rejects { _ = try RecoveryJournalDocument.decode(JSONSerialization.data(withJSONObject: object)) })
        }
    }

    func testJournalRejectsOversizedTruncatedAndInvalidUTF8() {
        for bytes in [Data(repeating: 0x20, count: RecoveryJournalDocument.maximumBytes + 1), Data("{".utf8), Data([0xFF, 0xFE])] {
            XCTAssertTrue(rejects { _ = try RecoveryJournalDocument.decode(bytes) })
        }
    }

    func testJournalRejectsDuplicateDisplaysAndTooManyRecords() {
        let record = RecoveryDisplaySnapshot(identity: displayID, gammaModified: true)
        XCTAssertTrue(rejects { _ = try RecoveryJournalDocument(displays: [record, record]).encoded() })
        let records = (0...RecoveryJournalDocument.maximumDisplays).map { _ in RecoveryDisplaySnapshot(identity: UUID(), gammaModified: true) }
        XCTAssertTrue(rejects { _ = try RecoveryJournalDocument(displays: records).encoded() })
    }

    func testJournalRejectsInvalidBrightnessAndVCPValues() {
        for value in [Double.nan, .infinity, -0.1, 1.1] {
            let record = RecoveryDisplaySnapshot(identity: displayID, brightness: RecoveryBrightnessSnapshot(kind: .apple, value: value))
            XCTAssertTrue(rejects { _ = try RecoveryJournalDocument(displays: [record]).encoded() })
        }
        for vcp in [RecoveryVCPSnapshot(code: 0x10, value: 10, maximum: 100),
                    RecoveryVCPSnapshot(code: 0x12, value: 101, maximum: 100),
                    RecoveryVCPSnapshot(code: 0x62, value: 0, maximum: 0),
                    RecoveryVCPSnapshot(code: 0x60, value: 0, maximum: 255),
                    RecoveryVCPSnapshot(code: 0x60, value: 256, maximum: 65535),
                    RecoveryVCPSnapshot(code: 0xD6, value: 6, maximum: 5)] {
            XCTAssertTrue(rejects { _ = try RecoveryJournalDocument(displays: [RecoveryDisplaySnapshot(identity: displayID, vcps: [vcp])]).encoded() })
        }
    }

    func testJournalRejectsDuplicateVCPsAndEmptyDisplay() {
        let vcp = RecoveryVCPSnapshot(code: 0x12, value: 50, maximum: 100)
        XCTAssertTrue(rejects { _ = try RecoveryJournalDocument(displays: [RecoveryDisplaySnapshot(identity: displayID, vcps: [vcp, vcp])]).encoded() })
        XCTAssertTrue(rejects { _ = try RecoveryJournalDocument(displays: [RecoveryDisplaySnapshot(identity: displayID)]).encoded() })
    }

    func testDisruptiveFlagsDistinguishWakeFromOffAndInput() {
        XCTAssertFalse(RecoveryDisplaySnapshot(identity: displayID, vcps: [RecoveryVCPSnapshot(code: 0xD6, value: 1, maximum: 5)]).hasDisruptiveChanges)
        XCTAssertTrue(RecoveryDisplaySnapshot(identity: displayID, vcps: [RecoveryVCPSnapshot(code: 0xD6, value: 4, maximum: 5)]).hasDisruptiveChanges)
        XCTAssertTrue(RecoveryDisplaySnapshot(identity: displayID, vcps: [RecoveryVCPSnapshot(code: 0x60, value: 17, maximum: 18)]).hasDisruptiveChanges)
    }

    func testRecoveryVisibilityNeverReplaysDarkBrightnessOrContrast() {
        XCTAssertEqual(RecoveryVisibilityPolicy.brightness(0), 0.5)
        XCTAssertEqual(RecoveryVisibilityPolicy.brightness(0.8), 0.8)
        XCTAssertNil(RecoveryVisibilityPolicy.brightness(.nan))
        XCTAssertNil(RecoveryVisibilityPolicy.brightness(-1))
        XCTAssertEqual(RecoveryVisibilityPolicy.contrast(0, currentMaximum: 100), 10)
        XCTAssertEqual(RecoveryVisibilityPolicy.contrast(0, currentMaximum: 1), 1)
        XCTAssertEqual(RecoveryVisibilityPolicy.contrast(65535, currentMaximum: 100), 100)
        XCTAssertNil(RecoveryVisibilityPolicy.contrast(10, currentMaximum: 0))
    }

    private func rejects(_ action: () throws -> Void) -> Bool {
        do { try action(); return false } catch { return true }
    }
}
