import Foundation

/// Separates physical backlight brightness from a software gamma multiplier.
public struct DisplaySettings: Codable, Equatable, Sendable {
    public var brightness: Double = 0.7
    public var softwareDimming: Double = 1
    public var temperature: Double = 6500
    public var red: Double = 1
    public var green: Double = 1
    public var blue: Double = 1

    public init() {}

    /// Returns finite, supported values before anything is sent to a display.
    public func normalized() -> DisplaySettings {
        var result = self
        result.brightness = Self.clamp(brightness, to: 0...1, fallback: 0.7)
        result.softwareDimming = Self.clamp(softwareDimming, to: 0...1, fallback: 1)
        result.temperature = Self.clamp(temperature, to: 2500...10000, fallback: 6500)
        result.red = Self.clamp(red, to: 0...1, fallback: 1)
        result.green = Self.clamp(green, to: 0...1, fallback: 1)
        result.blue = Self.clamp(blue, to: 0...1, fallback: 1)
        return result
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>, fallback: Double) -> Double {
        guard value.isFinite else { return fallback }
        return min(range.upperBound, max(range.lowerBound, value))
    }
}

public enum ColorTransform {
    /// A perceptual warm/cool approximation, not an ICC or colorimetric calibration.
    /// Relative powers provide a continuous curve around an exactly neutral 6500 K.
    /// Only attenuation is used so we never amplify or clip a calibrated gamma table.
    public static func channelMultipliers(settings: DisplaySettings) -> (red: Float, green: Float, blue: Float) {
        let safe = settings.normalized()
        let relativeTemperature = safe.temperature / 6500
        let temperatureRed: Double
        let temperatureGreen: Double
        let temperatureBlue: Double

        if relativeTemperature <= 1 {
            temperatureRed = 1
            temperatureGreen = pow(relativeTemperature, 0.4)
            temperatureBlue = pow(relativeTemperature, 1.5)
        } else {
            temperatureRed = pow(1 / relativeTemperature, 0.45)
            temperatureGreen = pow(1 / relativeTemperature, 0.18)
            temperatureBlue = 1
        }

        return (
            Float(temperatureRed * safe.red * safe.softwareDimming),
            Float(temperatureGreen * safe.green * safe.softwareDimming),
            Float(temperatureBlue * safe.blue * safe.softwareDimming)
        )
    }
}

public struct DisplayPreset: Codable, Identifiable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    public var settings: DisplaySettings

    public init(id: UUID = UUID(), name: String, settings: DisplaySettings) {
        self.id = id
        self.name = name
        self.settings = settings
    }
}

public enum BuiltInPresets {
    public static let all: [DisplayPreset] = {
        var day = DisplaySettings()
        day.brightness = 0.8

        var night = DisplaySettings()
        night.brightness = 0.3
        night.temperature = 3500
        night.softwareDimming = 0.8

        var reading = DisplaySettings()
        reading.brightness = 0.55
        reading.temperature = 4500

        return [
            DisplayPreset(id: UUID(uuidString: "783D61A3-F703-4C9B-811A-000000000001")!, name: "Día", settings: day),
            DisplayPreset(id: UUID(uuidString: "783D61A3-F703-4C9B-811A-000000000002")!, name: "Noche", settings: night),
            DisplayPreset(id: UUID(uuidString: "783D61A3-F703-4C9B-811A-000000000003")!, name: "Lectura", settings: reading)
        ]
    }()
}
