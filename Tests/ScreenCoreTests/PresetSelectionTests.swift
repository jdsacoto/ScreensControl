import XCTest
@testable import ScreenCore

final class PresetSelectionTests: XCTestCase {
    private let laptop = "laptop-uuid"
    private let monitor = "monitor-uuid"
    private let day = BuiltInPresets.all[0]
    private let night = BuiltInPresets.all[1]
    private var original: DisplaySettings {
        var settings = DisplaySettings()
        settings.brightness = 0.41
        settings.temperature = 5840
        settings.red = 0.94
        settings.green = 0.86
        settings.blue = 0.78
        settings.softwareDimming = 0.69
        return settings
    }

    func testApplyingFirstPresetMarksItAndSavesAllCurrentSettings() {
        var selection = PresetSelection()
        XCTAssertNil(selection.activePreset(for: laptop))
        selection.apply(day.id, to: laptop, current: original)
        XCTAssertEqual(selection.activePreset(for: laptop), day.id)
        XCTAssertEqual(selection.removePreset(from: laptop), original)
    }

    func testSwitchingAndReapplyingPresetsPreservesTheFirstSnapshot() {
        var selection = PresetSelection()
        selection.apply(day.id, to: laptop, current: original)
        selection.apply(day.id, to: laptop, current: day.settings)
        selection.apply(night.id, to: laptop, current: day.settings)
        XCTAssertEqual(selection.activePreset(for: laptop), night.id)
        XCTAssertEqual(selection.removePreset(from: laptop), original)
    }

    func testSelectingNoPresetConsumesTheSnapshotAndStartsANewCycle() {
        var selection = PresetSelection()
        selection.apply(night.id, to: laptop, current: original)
        XCTAssertEqual(selection.removePreset(from: laptop), original)
        XCTAssertNil(selection.activePreset(for: laptop))
        XCTAssertNil(selection.removePreset(from: laptop))
        selection.apply(night.id, to: laptop, current: day.settings)
        XCTAssertEqual(selection.removePreset(from: laptop), day.settings)
    }

    func testSelectingNoPresetWithoutAnActivePresetDoesNothing() {
        var selection = PresetSelection()
        XCTAssertNil(selection.removePreset(from: laptop))
        XCTAssertNil(selection.activePreset(for: laptop))
    }

    func testManualAdjustmentDiscardsSnapshotAndSubsequentProfileUsesEditedValues() {
        var selection = PresetSelection()
        selection.apply(day.id, to: laptop, current: original)
        selection.clear(for: laptop)
        XCTAssertNil(selection.activePreset(for: laptop))
        XCTAssertNil(selection.removePreset(from: laptop))
        var edited = day.settings
        edited.red = 0.29
        selection.apply(night.id, to: laptop, current: edited)
        XCTAssertEqual(selection.removePreset(from: laptop), edited)
    }

    func testRestoringEverythingClearsEverySelectionAndSnapshot() {
        var selection = PresetSelection()
        selection.apply(day.id, to: laptop, current: original)
        selection.apply(night.id, to: monitor, current: night.settings)
        selection.clearAll()
        for stableID in [laptop, monitor] {
            XCTAssertNil(selection.activePreset(for: stableID))
            XCTAssertNil(selection.removePreset(from: stableID))
        }
    }

    func testDeletingActivePresetClearsOnlyDisplaysUsingIt() {
        let custom = UUID()
        var selection = PresetSelection()
        selection.apply(custom, to: laptop, current: original)
        selection.apply(custom, to: monitor, current: night.settings)
        selection.apply(night.id, to: "projector", current: day.settings)
        selection.deletePreset(custom)
        for stableID in [laptop, monitor] {
            XCTAssertNil(selection.activePreset(for: stableID))
            XCTAssertNil(selection.removePreset(from: stableID))
        }
        XCTAssertEqual(selection.activePreset(for: "projector"), night.id)
        XCTAssertEqual(selection.removePreset(from: "projector"), day.settings)
    }

    func testDisplaysCanApplySwitchAndLeaveTheirPresetsIndependently() {
        var selection = PresetSelection()
        selection.apply(day.id, to: laptop, current: original)
        selection.apply(night.id, to: monitor, current: day.settings)
        selection.apply(day.id, to: monitor, current: night.settings)
        XCTAssertEqual(selection.activePreset(for: laptop), day.id)
        XCTAssertEqual(selection.removePreset(from: monitor), day.settings)
        XCTAssertNil(selection.activePreset(for: monitor))
        XCTAssertEqual(selection.activePreset(for: laptop), day.id)
        XCTAssertEqual(selection.removePreset(from: laptop), original)
    }
}
