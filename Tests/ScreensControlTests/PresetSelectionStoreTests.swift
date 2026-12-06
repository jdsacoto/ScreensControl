import ScreenCore
import XCTest
@testable import ScreensControl

final class PresetSelectionStoreTests: XCTestCase {
    private let day = BuiltInPresets.all.first { $0.name == "Día" }!
    private let night = BuiltInPresets.all.first { $0.name == "Noche" }!

    @MainActor private func demo() -> DisplayStore {
        let store = DisplayStore(demo: true)
        store.refresh()
        return store
    }

    @MainActor func testClearingNightRestoresOnlySelectedScreensImageSettings() {
        let store = demo()
        let builtIn = store.displays.first(where: \.builtIn)!
        let external = store.displays.first { !$0.builtIn }!
        store.selectedID = external.id
        store.setBrightness(external.id, value: 0.57)
        store.setColor(external.id) {
            $0.temperature = 5150
            $0.red = 0.04
            $0.green = 0.86
            $0.blue = 0.73
            $0.softwareDimming = 0.91
        }
        let original = store.selected!.settings
        XCTAssertNil(store.activePreset(for: external))
        store.applyPreset(night)
        XCTAssertEqual(store.selected?.settings, night.settings)
        store.setVCP(external.id, code: 0x12, value: 0.43)
        store.setVCP(external.id, code: 0x62, value: 0.22)
        store.switchInput(external.id, identity: external.stableID, input: 0x11)
        store.toggleBlackout(external.id)
        XCTAssertEqual(store.activePreset(for: external), night.id)

        store.clearPreset()

        XCTAssertNil(store.activePreset(for: external))
        XCTAssertEqual(store.selected?.settings, original)
        XCTAssertEqual(store.selected?.contrast, 0.43)
        XCTAssertEqual(store.selected?.volume, 0.22)
        XCTAssertEqual(store.selected?.input, 0x11)
        XCTAssertEqual(store.selected?.blackedOut, true)
        XCTAssertEqual(store.displays.first(where: \.builtIn)?.settings, builtIn.settings)
        XCTAssertNil(store.activePreset(for: builtIn))
    }

    @MainActor func testDayThenNightOnBuiltInReturnsToOriginalWithoutSyncingEitherTransition() {
        let store = demo()
        let builtIn = store.displays.first(where: \.builtIn)!
        let external = store.displays.first { !$0.builtIn }!
        store.selectedID = external.id
        store.applyPreset(night)
        store.syncEnabled = true
        store.selectedID = builtIn.id

        for preset in [day, night] {
            store.applyPreset(preset)
            XCTAssertEqual(store.activePreset(for: builtIn), preset.id)
            XCTAssertEqual(store.selected?.settings, preset.settings)
            XCTAssertEqual(store.displays.first { !$0.builtIn }?.settings, night.settings)
            XCTAssertEqual(store.activePreset(for: external), night.id)
        }
        store.clearPreset()

        XCTAssertNil(store.activePreset(for: builtIn))
        XCTAssertEqual(store.selected?.settings, builtIn.settings)
        XCTAssertEqual(store.displays.first { !$0.builtIn }?.settings, night.settings)
        XCTAssertEqual(store.activePreset(for: external), night.id)
    }

    @MainActor func testManualBrightnessDiscardsSelectionAndKeepsAdjustedImage() {
        let store = demo()
        let screen = store.selected!
        store.applyPreset(night)
        store.setBrightness(screen.id, value: 0.66)
        var adjusted = night.settings
        adjusted.brightness = 0.66
        XCTAssertNil(store.activePreset(for: screen))
        store.clearPreset()
        XCTAssertEqual(store.selected?.settings, adjusted)
    }

    @MainActor func testEachManualColorControlDiscardsTheActivePreset() {
        let store = demo()
        let screen = store.selected!
        let edits: [(WritableKeyPath<DisplaySettings, Double>, Double)] = [
            (\.temperature, 4720), (\.red, 0.85), (\.green, 0.76),
            (\.blue, 0.65), (\.softwareDimming, 0.95)
        ]
        for (field, value) in edits {
            store.applyPreset(day)
            store.setColor(screen.id) { $0[keyPath: field] = value }
            XCTAssertNil(store.activePreset(for: screen))
            store.clearPreset()
            var adjusted = day.settings
            adjusted[keyPath: field] = value
            XCTAssertEqual(store.selected?.settings, adjusted)
        }
    }

    @MainActor func testClearingToVeryDarkSnapshotArmsProtectionAndCanRecoverTheVisibleImage() {
        let store = demo()
        let screen = store.selected!
        store.setBrightness(screen.id, value: 0.02)
        let dark = store.selected!.settings
        store.applyPreset(day)
        // Resolve the first preview while Día is visible. Only «Sin perfil»
        // can arm the second preview observed below.
        store.revertDarkAdjustments()
        XCTAssertTrue(store.darkAdjustmentNames.isEmpty)
        XCTAssertEqual(store.activePreset(for: screen), day.id)

        store.clearPreset()

        XCTAssertEqual(store.selected?.settings, dark)
        XCTAssertEqual(store.darkAdjustmentNames, [screen.name])
        store.revertDarkAdjustments()
        XCTAssertTrue(store.darkAdjustmentNames.isEmpty)
        XCTAssertEqual(store.selected?.settings, day.settings)
        XCTAssertNil(store.activePreset(for: screen))
    }

    @MainActor func testRestoreOneDisplayAndEmergencyRecoveryClearTheAffectedSelections() {
        let store = demo()
        let builtIn = store.displays.first(where: \.builtIn)!
        let external = store.displays.first { !$0.builtIn }!
        store.selectedID = builtIn.id
        store.applyPreset(day)
        store.selectedID = external.id
        store.applyPreset(night)
        store.restore(builtIn.id)
        XCTAssertNil(store.activePreset(for: builtIn))
        XCTAssertEqual(store.activePreset(for: external), night.id)
        XCTAssertEqual(store.selected?.settings, night.settings)

        store.emergencyRecoverDisplays()

        XCTAssertNil(store.activePreset(for: external))
        store.clearPreset()
        XCTAssertEqual(store.selected?.settings, external.settings)
    }

    @MainActor func testReplacementDisplayWithReusedIDDoesNotInheritSelectionOrSnapshot() {
        let store = demo()
        let original = store.displays.first { !$0.builtIn }!
        let index = store.index(original.id)!
        store.selectedID = original.id
        store.applyPreset(night)
        XCTAssertEqual(store.activePreset(for: original), night.id)

        var settings = DisplaySettings()
        settings.brightness = 0.51
        settings.temperature = 5700
        let replacement = DisplayItem(id: original.id, stableID: UUID().uuidString, name: "Otro monitor",
            builtIn: false, isMain: false, resolution: original.resolution, backend: original.backend,
            gammaSupported: true, settings: settings)
        store.displays[index] = replacement
        XCTAssertNil(store.activePreset(for: replacement))
        store.clearPreset()
        XCTAssertEqual(store.selected?.settings, settings)

        store.applyPreset(day)
        XCTAssertEqual(store.activePreset(for: replacement), day.id)
        store.clearPreset()
        XCTAssertEqual(store.selected?.settings, settings)
        XCTAssertNil(store.activePreset(for: replacement))
    }

    @MainActor func testBlockedSuspendedAndDisconnectedDisplaysRejectApplyAndClear() {
        let store = demo()
        let screen = store.displays.first { !$0.builtIn }!
        let index = store.index(screen.id)!
        store.selectedID = screen.id
        store.applyPreset(night)
        @MainActor func checkBothActions() {
            store.applyPreset(day)
            XCTAssertEqual(store.activePreset(for: screen), night.id)
            XCTAssertEqual(store.selected?.settings, night.settings)
            store.clearPreset()
            XCTAssertEqual(store.activePreset(for: screen), night.id)
            XCTAssertEqual(store.selected?.settings, night.settings)
        }

        store.restoring = true
        checkBothActions()
        store.restoring = false
        store.displays[index].suspended = true
        checkBothActions()
        store.displays[index].suspended = false
        store.displays[index].disconnected = true
        checkBothActions()

        store.displays[index].disconnected = false
        store.clearPreset()
        XCTAssertNil(store.activePreset(for: screen))
        XCTAssertEqual(store.selected?.settings, screen.settings)
    }
}
