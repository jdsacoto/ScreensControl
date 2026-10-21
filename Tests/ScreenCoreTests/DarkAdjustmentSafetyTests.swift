import XCTest
@testable import ScreenCore

final class DarkAdjustmentSafetyTests: XCTestCase {
    func testNormalAndBuiltInPresetsStayVisible() {
        XCTAssertFalse(DarkAdjustmentSafety.requiresReversion(DisplaySettings()))
        for preset in BuiltInPresets.all { XCTAssertFalse(DarkAdjustmentSafety.requiresReversion(preset.settings)) }
    }

    func testBlackAndCombinedLowSettingsRequireRecovery() {
        var settings = DisplaySettings()
        settings.softwareDimming = 0
        XCTAssertTrue(DarkAdjustmentSafety.requiresReversion(settings))
        settings.softwareDimming = 1
        settings.red = 0; settings.green = 0; settings.blue = 0
        XCTAssertTrue(DarkAdjustmentSafety.requiresReversion(settings))
        settings = DisplaySettings(); settings.brightness = 0
        XCTAssertTrue(DarkAdjustmentSafety.requiresReversion(settings))
        settings.brightness = 0.2; settings.softwareDimming = 0.2
        XCTAssertTrue(DarkAdjustmentSafety.requiresReversion(settings))
    }

    func testNormalColorEditingAndFiniteNormalization() {
        var settings = DisplaySettings()
        settings.red = 0
        XCTAssertFalse(DarkAdjustmentSafety.requiresReversion(settings))
        settings.brightness = .nan; settings.softwareDimming = .infinity
        XCTAssertTrue(DarkAdjustmentSafety.visibility(of: settings).isFinite)
    }

    func testPreviewPreservesExactVisibleBaselineAndFixedDeadline() {
        var settings = DisplaySettings(); settings.temperature = 4500
        let preview = DarkAdjustmentPreview(previous: settings, startedAt: 100)
        XCTAssertEqual(preview.original, settings)
        XCTAssertFalse(preview.hasExpired(at: 114.99))
        XCTAssertTrue(preview.hasExpired(at: 115))
        XCTAssertTrue(preview.hasExpired(at: .nan))
    }

    func testAlreadyBlackBaselineRecoversToVisibleNeutralValues() {
        var settings = DisplaySettings(); settings.softwareDimming = 0; settings.brightness = 0
        let preview = DarkAdjustmentPreview(previous: settings, startedAt: 0)
        XCTAssertFalse(DarkAdjustmentSafety.requiresReversion(preview.original))
        XCTAssertEqual(preview.original.brightness, 0.5)
        XCTAssertEqual(preview.original.temperature, 6500)
        XCTAssertEqual(preview.original.softwareDimming, 1)
    }
}
