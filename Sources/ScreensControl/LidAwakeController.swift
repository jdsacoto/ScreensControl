import AppKit
import Foundation
import IOKit.ps
import ScreenCore

/// Keeps the Mac running with the lid closed. macOS only allows this through
/// `pmset disablesleep`, which needs an administrator. The user types the
/// password in macOS's own dialog; this app never sees or stores it.
///
/// One root shell lives while the mode is on. It restores normal sleep when the
/// switch is turned off, when this app exits or crashes, and on its own exit.
@MainActor final class LidAwakeController: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var busy = false
    /// `SleepDisabled` is set although no helper of this session is running.
    @Published private(set) var leftover = false
    @Published var message: String?
    let demo: Bool

    private var helper: Process?
    private var flagURL: URL?
    private var confirmation: Timer?
    private var safety: Timer?
    private var confirmationDeadline: TimeInterval = 0

    init(demo: Bool) {
        self.demo = demo
        if !demo {
            Self.removeStaleFlags()
            refresh()
        }
    }

    func setEnabled(_ on: Bool) {
        guard !busy, on != enabled else { return }
        message = nil
        if demo { enabled = on; return }
        if on { start() } else { stop(reason: nil) }
    }

    /// Asks for the password once more to clear a value left by an earlier session.
    func restoreNormalSleep() {
        guard !demo, !busy, !enabled, leftover else { return }
        busy = true
        run(script: "/usr/bin/pmset -a disablesleep 0") { [weak self] _ in
            self?.busy = false
            self?.refresh()
        }
    }

    func refresh() {
        guard !demo else { return }
        Self.readSleepDisabled { [weak self] disabled in
            guard let self else { return }
            self.leftover = disabled == true && self.helper == nil
        }
    }

    /// Called on quit. The helper also notices that this process is gone.
    func shutdown() {
        if let flagURL { try? FileManager.default.removeItem(at: flagURL) }
        flagURL = nil
    }

    private func start() {
        let pid = ProcessInfo.processInfo.processIdentifier
        Self.removeStaleFlags()
        let candidates = Self.flagDirectories().map {
            $0.appendingPathComponent(LidAwakePolicy.flagName(pid: pid), isDirectory: false)
        }
        for flag in candidates {
            guard let script = LidAwakePolicy.helperScript(pid: pid, flagPath: flag.path) else { continue }
            try? FileManager.default.createDirectory(at: flag.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard FileManager.default.createFile(atPath: flag.path, contents: Data(), attributes: [.posixPermissions: 0o600])
            else { continue }
            flagURL = flag
            busy = true
            helper = run(script: script) { [weak self] status in self?.helperExited(status) }
            guard helper != nil else { break }
            awaitConfirmation()
            return
        }
        busy = false
        shutdown()
        message = "No se pudo preparar el modo de tapa cerrada."
    }

    private func stop(reason: String?) {
        guard helper != nil else { enabled = false; return }
        busy = true
        if let reason { message = reason }
        shutdown() // the helper restores normal sleep within two seconds
    }

    private func helperExited(_ status: Int32) {
        let wasEnabled = enabled
        helper = nil
        confirmation?.invalidate(); confirmation = nil
        safety?.invalidate(); safety = nil
        shutdown()
        enabled = false
        busy = false
        if !wasEnabled && status != 0 && message == nil {
            message = "No se activó: la contraseña se canceló o macOS rechazó el cambio."
        }
        refresh()
    }

    /// The switch turns on only when macOS reports the setting as applied.
    private func awaitConfirmation() {
        confirmationDeadline = ProcessInfo.processInfo.systemUptime + LidAwakePolicy.confirmationTimeout
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.helper != nil, !self.enabled else { return }
                if ProcessInfo.processInfo.systemUptime > self.confirmationDeadline {
                    self.stop(reason: LidAwakePolicy.timeoutMessage)
                    return
                }
                Self.readSleepDisabled { [weak self] disabled in
                    guard let self, self.helper != nil, !self.enabled, disabled == true else { return }
                    self.confirmation?.invalidate(); self.confirmation = nil
                    self.enabled = true
                    self.busy = false
                    self.leftover = false
                    self.startSafetyChecks()
                }
            }
        }
        confirmation = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func startSafetyChecks() {
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.enabled else { return }
                if let reason = LidAwakePolicy.stopReason(power: Self.power(), thermal: Self.thermal()) {
                    self.stop(reason: reason)
                }
            }
        }
        safety = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    /// Fixed text plus this process's own PID and a validated path; see LidAwakePolicy.
    @discardableResult private func run(script: String, completion: @escaping @MainActor (Int32) -> Void) -> Process? {
        guard !script.contains("\""), !script.contains("\\") else { return nil }
        let source = "do shell script \"\(script)\" with prompt " +
            "\"ScreensControl quiere cambiar el reposo del Mac con la tapa cerrada.\" with administrator privileges"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", source]
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C", "LC_ALL": "C"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(status) } }
        }
        do { try process.run() } catch { return nil }
        return process
    }

    nonisolated private static func flagDirectories() -> [URL] {
        [
            FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
                .appendingPathComponent("ScreensControl", isDirectory: true),
            URL(fileURLWithPath: "/private/tmp", isDirectory: true)
        ].compactMap { $0 }
    }

    /// A crash leaves the empty flag of the dead process behind. The helper has
    /// already restored sleep by then; only the file remains. Flags of running
    /// processes, including any other copy of this app, are kept.
    nonisolated private static func removeStaleFlags() {
        let own = ProcessInfo.processInfo.processIdentifier
        for directory in flagDirectories() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { continue }
            for name in names {
                guard let pid = LidAwakePolicy.flagPID(fileName: name), pid != own,
                      kill(pid, 0) == -1, errno == ESRCH else { continue }
                try? FileManager.default.removeItem(at: directory.appendingPathComponent(name, isDirectory: false))
            }
        }
    }

    nonisolated private static func readSleepDisabled(_ completion: @escaping @MainActor (Bool?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["-g"]
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            var value: Bool?
            if (try? process.run()) != nil {
                let data = (try? output.fileHandleForReading.readToEnd()) ?? Data()
                process.waitUntilExit()
                value = LidAwakePolicy.sleepDisabled(inPMSetOutput: String(decoding: data.prefix(16_384), as: UTF8.self))
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(value) } }
        }
    }

    nonisolated private static func power() -> LidAwakePolicy.Power {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return .init(onBattery: false, percent: nil)
        }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            let onBattery = description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue
            var percent: Int?
            if let current = description[kIOPSCurrentCapacityKey] as? Int,
               let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                percent = Int((Double(current) / Double(maximum) * 100).rounded())
            }
            return .init(onBattery: onBattery, percent: percent)
        }
        return .init(onBattery: false, percent: nil)
    }

    nonisolated private static func thermal() -> LidAwakePolicy.Thermal {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return .nominal
        case .fair: return .fair
        case .serious: return .serious
        case .critical: return .critical
        @unknown default: return .serious
        }
    }
}
