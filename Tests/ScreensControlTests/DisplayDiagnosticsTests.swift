import XCTest
@testable import ScreensControl

final class DisplayDiagnosticsTests: XCTestCase {
    func testReportsOnlineDisplaysAndSkipsProbingPlaceholder() {
        // IDs, vendors and external pixel dimensions follow the cable test.
        // The remaining values are synthetic so swapped fields are detectable.
        let screens = [
            DisplayDiagnostics(id: 3, builtIn: false, vendor: 19501, model: 101, serial: 12345,
                pixelWidth: 3440, pixelHeight: 1440, physicalSizeMM: CGSize(width: 797, height: 334)),
            DisplayDiagnostics(id: 7, builtIn: false, vendor: 1970170734, model: 0, serial: 0,
                pixelWidth: 1920, pixelHeight: 1080, physicalSizeMM: .zero),
            DisplayDiagnostics(id: 1, builtIn: true, vendor: 1552, model: 202, serial: 98765,
                pixelWidth: 3024, pixelHeight: 1964, physicalSizeMM: CGSize(width: 302, height: 196))
        ]
        var probed: [UInt32] = []
        let rows = screens.map { screen in
            screen.report {
                probed.append(screen.id)
                return ["gamma": true]
            }
        }
        XCTAssertTrue(JSONSerialization.isValidJSONObject(rows))
        for (row, screen) in zip(rows, screens) {
            XCTAssertEqual(row["id"] as? UInt32, screen.id)
            XCTAssertEqual(row["builtIn"] as? Bool, screen.builtIn)
            XCTAssertEqual(row["vendor"] as? UInt32, screen.vendor)
            XCTAssertEqual(row["model"] as? UInt32, screen.model)
            XCTAssertEqual(row["serial"] as? UInt32, screen.serial)
            XCTAssertEqual(row["resolutionPixels"] as? [String: Int],
                           ["width": screen.pixelWidth, "height": screen.pixelHeight])
            XCTAssertEqual(row["physicalSizeMM"] as? [String: CGFloat],
                           ["width": screen.physicalSizeMM.width, "height": screen.physicalSizeMM.height])
        }
        XCTAssertEqual(rows.compactMap { $0["placeholder"] as? Bool }, [false, true, false])
        XCTAssertEqual(probed, [3, 1])
        XCTAssertNil(rows[1]["gamma"])
    }
}
