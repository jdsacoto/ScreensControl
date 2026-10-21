import XCTest
@testable import ScreenCore

final class DisplaySettingsTests: XCTestCase {
    func testNormalizationClampsFiniteValuesAndReplacesNonFiniteValues() {
        var settings = DisplaySettings()
        settings.brightness = .nan
        settings.softwareDimming = .infinity
        settings.temperature = -.infinity
        settings.red = -0.5
        settings.green = 2
        settings.blue = .nan

        let safe = settings.normalized()
        XCTAssertEqual(safe.brightness, 0.7)
        XCTAssertEqual(safe.softwareDimming, 1)
        XCTAssertEqual(safe.temperature, 6500)
        XCTAssertEqual(safe.red, 0)
        XCTAssertEqual(safe.green, 1)
        XCTAssertEqual(safe.blue, 1)

        settings.brightness = 10
        settings.softwareDimming = -10
        settings.temperature = 100000
        XCTAssertEqual(settings.normalized().brightness, 1)
        XCTAssertEqual(settings.normalized().softwareDimming, 0)
        XCTAssertEqual(settings.normalized().temperature, 10000)
        settings.temperature = -100
        XCTAssertEqual(settings.normalized().temperature, 2500)
    }

    func testNeutralSettingsPreserveEveryChannelExactly() {
        let channels = ColorTransform.channelMultipliers(settings: DisplaySettings())
        XCTAssertEqual(channels.red, 1)
        XCTAssertEqual(channels.green, 1)
        XCTAssertEqual(channels.blue, 1)
    }

    func testWarmerTemperatureAttenuatesBlueMoreThanGreenAndRed() {
        var settings = DisplaySettings()
        settings.temperature = 3500
        let warm = ColorTransform.channelMultipliers(settings: settings)
        XCTAssertEqual(warm.red, 1)
        XCTAssertLessThan(warm.blue, warm.green)
        XCTAssertLessThan(warm.green, warm.red)
        settings.temperature = 4500
        let lessWarm = ColorTransform.channelMultipliers(settings: settings)
        XCTAssertLessThan(warm.blue, lessWarm.blue)
    }

    func testCoolTemperatureAttenuatesRedWithoutAmplifyingBlue() {
        var settings = DisplaySettings()
        settings.temperature = 10000
        let cool = ColorTransform.channelMultipliers(settings: settings)
        XCTAssertEqual(cool.blue, 1)
        XCTAssertLessThan(cool.red, cool.green)
        XCTAssertLessThan(cool.green, cool.blue)
    }

    func testZeroSoftwareDimmingProducesBlackAndIgnoresPhysicalBrightness() {
        var settings = DisplaySettings()
        settings.softwareDimming = 0
        let black = ColorTransform.channelMultipliers(settings: settings)
        XCTAssertEqual(black.red, 0)
        XCTAssertEqual(black.green, 0)
        XCTAssertEqual(black.blue, 0)

        settings.softwareDimming = 1
        settings.brightness = 0
        let physicalOff = ColorTransform.channelMultipliers(settings: settings)
        XCTAssertEqual(physicalOff.red, 1)
        XCTAssertEqual(physicalOff.green, 1)
        XCTAssertEqual(physicalOff.blue, 1)
    }

    func testPerChannelControlsComposeWithSoftwareDimming() {
        var settings = DisplaySettings()
        settings.softwareDimming = 0.5
        settings.red = 0.8
        settings.green = 0.6
        settings.blue = 0.4
        let channels = ColorTransform.channelMultipliers(settings: settings)
        XCTAssertEqual(channels.red, 0.4, accuracy: 0.00001)
        XCTAssertEqual(channels.green, 0.3, accuracy: 0.00001)
        XCTAssertEqual(channels.blue, 0.2, accuracy: 0.00001)
    }

    func testEverySupportedTemperatureProducesFiniteBoundedChannels() {
        var settings = DisplaySettings()
        for temperature in stride(from: 2500.0, through: 10000.0, by: 10) {
            settings.temperature = temperature
            let channels = ColorTransform.channelMultipliers(settings: settings)
            for channel in [channels.red, channels.green, channels.blue] {
                XCTAssertTrue(channel.isFinite)
                XCTAssertTrue((0...1).contains(channel))
            }
        }
    }

    func testPresetJSONRoundTripPreservesRestorableSettingsAndIdentity() throws {
        let original = BuiltInPresets.all
        let json = try JSONEncoder().encode(original)
        let restored = try JSONDecoder().decode([DisplayPreset].self, from: json)
        XCTAssertEqual(restored, original)
        XCTAssertEqual(Set(restored.map(\.id)).count, 3)
        XCTAssertEqual(restored.map(\.name), ["Día", "Noche", "Lectura"])
    }
}
