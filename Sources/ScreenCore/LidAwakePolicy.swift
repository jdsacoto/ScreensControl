import Foundation

/// Keeping a closed MacBook awake removes macOS's own protection against a
/// machine running inside a bag. These limits put a floor under that risk.
public enum LidAwakePolicy {
    public static let minimumBatteryPercent = 20
    /// How long the app waits for the password and for macOS to apply the setting.
    public static let confirmationTimeout: TimeInterval = 120
    public static let flagPrefix = "lid-awake-"

    /// Shown when the password did not arrive in time. The prompt may still be
    /// open; typing the password then only restores normal sleep at once.
    public static var timeoutMessage: String {
        let minutes = Int((confirmationTimeout / 60).rounded())
        return "Se canceló: pasaron \(minutes) minutos sin la contraseña. Si el diálogo de macOS sigue abierto, " +
            "pulsa Cancelar y vuelve a encender el switch."
    }

    public enum Thermal: Sendable { case nominal, fair, serious, critical }

    public struct Power: Equatable, Sendable {
        public let onBattery: Bool
        public let percent: Int?
        public init(onBattery: Bool, percent: Int?) {
            self.onBattery = onBattery
            self.percent = percent
        }
    }

    /// A reason to return to normal sleep, or nil while it is reasonable to continue.
    public static func stopReason(power: Power, thermal: Thermal) -> String? {
        if thermal == .serious || thermal == .critical {
            return "El Mac está demasiado caliente; se ha devuelto el reposo normal."
        }
        if power.onBattery, let percent = power.percent, percent <= minimumBatteryPercent {
            return "Batería al \(percent) %; se ha devuelto el reposo normal."
        }
        return nil
    }

    /// Reads the `SleepDisabled` value from the output of `pmset -g`.
    public static func sleepDisabled(inPMSetOutput text: String) -> Bool? {
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard fields.count == 2, fields[0] == "SleepDisabled" else { continue }
            return fields[1] == "1" ? true : (fields[1] == "0" ? false : nil)
        }
        return nil
    }

    public static func flagName(pid: Int32) -> String { flagPrefix + String(pid) }

    /// The app PID in a flag file name (`lid-awake-<pid>`), or nil for any other name.
    public static func flagPID(fileName: String) -> Int32? {
        guard fileName.hasPrefix(flagPrefix) else { return nil }
        let digits = fileName.dropFirst(flagPrefix.count)
        guard (1...10).contains(digits.count), digits.allSatisfy({ ("0"..."9").contains($0) }),
              let pid = Int32(digits), pid > 1 else { return nil }
        return pid
    }

    /// The root command line. It enables the setting, waits while the app with
    /// `pid` lives and the flag file exists, and always restores normal sleep.
    /// Returns nil if the flag path cannot be embedded without quoting risks.
    public static func helperScript(pid: Int32, flagPath: String) -> String? {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/._- ")
        guard pid > 1, flagPath.hasPrefix("/"), !flagPath.contains(".."), flagPath.count <= 512,
              flagPath.allSatisfy(allowed.contains) else { return nil }
        return "trap '/usr/bin/pmset -a disablesleep 0' EXIT; /usr/bin/pmset -a disablesleep 1 || exit 1; " +
            "while /bin/kill -0 \(pid) 2>/dev/null && [ -e '\(flagPath)' ]; do /bin/sleep 2; done"
    }
}
