import AppKit
import Foundation
import IOKit.pwr_mgt

/// Sleeps all displays through macOS while allowing work to continue with the lid
/// open. This does not change brightness/gamma, disconnect a display, or prevent
/// explicit sleep, lid-close sleep, low-battery sleep or thermal protection.
@MainActor final class DisplaySleepController {
    var onWake: (() -> Void)?
    private(set) var isKeepingMacAwake = false
    /// Last display state reported by NSWorkspace, rather than inferred from an
    /// accepted pmset command. An external monitor may implement sleep differently.
    private(set) var displaysAreAsleep = false

    private var idleSleepAssertion: IOPMAssertionID?
    private var activeCycle: UUID?
    private var observedDisplaySleep = false
    private var commandAccepted = false
    private var activationTimer: Timer?
    private var confirmationTimer: Timer?
    private var lateSleepWakeDeadline: TimeInterval?
    private var command: DisplaySleepCommand?
    private var completions: [(Result<Void, Error>) -> Void] = []
    private var observers: [NSObjectProtocol] = []
    private let commandQueue = DispatchQueue(label: "app.screenscontrol.display-sleep", qos: .userInitiated)

    init(observeSystemSleep: Bool) {
        guard observeSystemSleep else { return }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.displaysAreAsleep = true
                let traceValues: [String: Double] = ControlTrace.enabled
                    ? ["idleSleepAssertionVerified": Self.ownsActiveIdleSleepAssertion() ? 1 : 0] : [:]
                ControlTrace.record(event: "displaysDidSleep", control: "Global sleep", displayID: 0, values: traceValues)
                if self.activeCycle == nil, let deadline = self.lateSleepWakeDeadline {
                    // A cancelled pmset may have exited before its display
                    // transition completed. Repair that one late transition,
                    // without creating an automatic sleep/wake loop.
                    self.lateSleepWakeDeadline = nil
                    if ProcessInfo.processInfo.systemUptime <= deadline { _ = Self.declareWakeActivity() }
                    return
                }
                guard self.activeCycle != nil,
                      self.commandAccepted || self.command?.wasLaunched == true else { return }
                self.observedDisplaySleep = true
                self.completeIfSleepConfirmed()
            }
        })
        observers.append(center.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.displaysAreAsleep = false
                ControlTrace.record(event: "displaysDidWake", control: "Global sleep", displayID: 0)
                guard self.activeCycle != nil, self.observedDisplaySleep else { return }
                // A genuine sleep->wake transition ends the cycle once. Never
                // automatically put the displays back to sleep on a notification.
                self.endCycle(requestWake: false, notify: true)
            }
        })
    }

    deinit {
        activationTimer?.invalidate()
        confirmationTimer?.invalidate()
        command?.cancel()
        if let idleSleepAssertion { IOPMAssertionRelease(idleSleepAssertion) }
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }

    /// Repeated calls join an in-flight request or return success for the active
    /// cycle. Success requires both pmset acceptance and NSWorkspace's display
    /// sleep notification. This is OS confirmation, not a panel measurement;
    /// External-monitor/dock wake behaviour still depends on the hardware.
    func sleepDisplays(completion: @escaping (Result<Void, Error>) -> Void) {
        if activeCycle != nil {
            if command != nil || !observedDisplaySleep { completions.append(completion) }
            else { completion(.success(())) }
            return
        }
        // Do not launch a second process while a cancelled one is draining.
        guard command == nil else { completion(.failure(DisplaySleepError.busy)); return }
        var assertion = IOPMAssertionID(kIOPMNullAssertionID)
        let status = IOPMAssertionCreateWithName(
            kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
            IOPMAssertionLevel(kIOPMAssertionLevelOn),
            "ScreensControl: work while displays sleep" as CFString, &assertion)
        guard status == kIOReturnSuccess else {
            completion(.failure(DisplaySleepError.assertion(status)))
            return
        }
        idleSleepAssertion = assertion
        isKeepingMacAwake = true
        let cycle = UUID()
        activeCycle = cycle
        lateSleepWakeDeadline = nil
        observedDisplaySleep = false
        commandAccepted = false
        completions = [completion]
        // Let mouse-up, popover dismissal and residual local HID activity settle
        // before asking powerd to sleep the displays. Cancellation during these
        // two seconds invalidates this timer and never launches a process.
        let timer = Timer(timeInterval: 2, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.activeCycle == cycle, self.activationTimer === timer else { return }
                self.activationTimer = nil
                self.startSleepCommand(cycle: cycle)
            }
        }
        activationTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func startSleepCommand(cycle: UUID) {
        guard activeCycle == cycle, command == nil else { return }
        let task = DisplaySleepCommand()
        command = task
        commandQueue.async { [weak self] in
            let result = task.run()
            Self.onMainRunLoop { [weak self] in
                guard let self else {
                    // Destruction/cancellation must not leave a late pmset
                    // request darkening the screens after recovery was requested.
                    if task.wasLaunched { _ = Self.declareWakeActivity() }
                    return
                }
                self.commandFinished(task, cycle: cycle, result: result)
            }
        }
    }

    /// Explicit recovery is idempotent. If pmset was already starting, cancel it
    /// and also wake again when that old process finishes (see commandFinished).
    func wakeDisplays() {
        endCycle(requestWake: true, notify: true)
    }

    /// Releases the idle-system-sleep prevention. Existing display sleep is left
    /// to macOS; an unfinished command is cancelled and any late sleep is repaired.
    func stopKeepingMacAwake() {
        endCycle(requestWake: false, notify: false)
    }

    private func endCycle(requestWake: Bool, notify: Bool) {
        let hadCycle = activeCycle != nil
        activationTimer?.invalidate()
        activationTimer = nil
        command?.cancel()
        if !observedDisplaySleep && (commandAccepted || command?.wasLaunched == true) {
            lateSleepWakeDeadline = ProcessInfo.processInfo.systemUptime + 10
        }
        activeCycle = nil
        observedDisplaySleep = false
        commandAccepted = false
        confirmationTimer?.invalidate()
        confirmationTimer = nil
        releaseIdleAssertion()
        if requestWake { _ = Self.declareWakeActivity() }
        if notify && hadCycle { onWake?() }
        finishCompletions(.failure(DisplaySleepError.cancelled))
    }

    private func commandFinished(_ task: DisplaySleepCommand, cycle: UUID, result: Result<Void, Error>) {
        guard command === task else { return }
        command = nil
        guard activeCycle == cycle else {
            // Cancellation can race with process launch or a successful pmset.
            // Always repair after its exit as well as at the initial wake call.
            if task.wasLaunched { _ = Self.declareWakeActivity() }
            finishCompletions(.failure(DisplaySleepError.cancelled))
            return
        }
        switch result {
        case .failure:
            if task.wasLaunched && !observedDisplaySleep {
                lateSleepWakeDeadline = ProcessInfo.processInfo.systemUptime + 10
            }
            activeCycle = nil
            observedDisplaySleep = false
            commandAccepted = false
            releaseIdleAssertion()
            if task.wasLaunched { _ = Self.declareWakeActivity() }
            finishCompletions(result)
        case .success:
            // Exit zero means "request accepted"; wait for the actual OS event.
            commandAccepted = true
            if observedDisplaySleep { completeIfSleepConfirmed() }
            else {
                let timer = Timer(timeInterval: 5, repeats: false) { [weak self] timer in
                    MainActor.assumeIsolated {
                        guard let self, self.activeCycle == cycle, self.confirmationTimer === timer else { return }
                        self.confirmationTimer = nil
                        self.activeCycle = nil
                        self.commandAccepted = false
                        self.lateSleepWakeDeadline = ProcessInfo.processInfo.systemUptime + 10
                        self.releaseIdleAssertion()
                        _ = Self.declareWakeActivity()
                        self.finishCompletions(.failure(DisplaySleepError.unconfirmed))
                    }
                }
                confirmationTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }
    }

    private func completeIfSleepConfirmed() {
        guard activeCycle != nil, commandAccepted, observedDisplaySleep, displaysAreAsleep else { return }
        confirmationTimer?.invalidate()
        confirmationTimer = nil
        finishCompletions(.success(()))
    }

    private func finishCompletions(_ result: Result<Void, Error>) {
        let callbacks = completions
        completions.removeAll()
        callbacks.forEach { $0(result) }
    }

    private func releaseIdleAssertion() {
        if let assertion = idleSleepAssertion {
            IOPMAssertionRelease(assertion)
            idleSleepAssertion = nil
        }
        isKeepingMacAwake = false
    }

    /// SDK: copied dictionary keyed by CFNumber PID, values CFArray<CFDictionary>.
    /// Inspect only our PID and emit a boolean; never log other processes/data.
    nonisolated private static func ownsActiveIdleSleepAssertion() -> Bool {
        var copied: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsByProcess(&copied) == kIOReturnSuccess,
              let dictionary = copied?.takeRetainedValue() as NSDictionary?,
              let assertions = dictionary[NSNumber(value: ProcessInfo.processInfo.processIdentifier)] as? [NSDictionary] else { return false }
        return assertions.contains { assertion in
            guard let type = assertion[kIOPMAssertionTypeKey as String] as? String,
                  type == kIOPMAssertionTypePreventUserIdleSystemSleep,
                  let level = assertion[kIOPMAssertionLevelKey as String] as? NSNumber else { return false }
            return level.intValue > 0
        }
    }

    /// The SDK documents this public call as powering on the display. It returns
    /// an assertion ID that can be reused for continuous activity. We need one
    /// pulse only, so release that ID immediately instead of keeping displays on.
    @discardableResult nonisolated private static func declareWakeActivity() -> IOReturn {
        var assertion = IOPMAssertionID(kIOPMNullAssertionID)
        let result = IOPMAssertionDeclareUserActivity(
            "ScreensControl: restore displays" as CFString, kIOPMUserActiveLocal, &assertion)
        if result == kIOReturnSuccess && assertion != kIOPMNullAssertionID {
            IOPMAssertionRelease(assertion)
        }
        return result
    }

    nonisolated private static func onMainRunLoop(_ action: @escaping @MainActor @Sendable () -> Void) {
        RunLoop.main.perform(inModes: [.common, .default, .eventTracking]) {
            MainActor.assumeIsolated { action() }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}

private enum DisplaySleepError: LocalizedError {
    case assertion(IOReturn)
    case launch(String)
    case command(Int32, String)
    case cancelled
    case timedOut
    case busy
    case unconfirmed

    var errorDescription: String? {
        switch self {
        case .assertion(let status): return "No se pudo mantener el Mac activo (IOKit \(status))."
        case .launch(let detail): return "No se pudo iniciar el reposo de pantallas: \(detail)"
        case .command(let status, let detail):
            return "macOS no aceptó el reposo de pantallas (pmset \(status))." + (detail.isEmpty ? "" : " \(detail)")
        case .cancelled: return "Se canceló el reposo de pantallas y se solicitó su reactivación."
        case .timedOut: return "macOS tardó demasiado en responder; se canceló el reposo y se solicitó reactivar las pantallas."
        case .busy: return "La solicitud anterior aún está terminando. Inténtalo de nuevo en un momento."
        case .unconfirmed: return "macOS aceptó la solicitud, pero no confirmó el reposo de las pantallas en 5 segundos. Se solicitó reactivarlas."
        }
    }
}

/// This owner confines Process access to a lock and runs/drains stderr off-main.
/// No shell, privilege escalation, synthesized input, or persistent pmset edits.
private final class DisplaySleepCommand: @unchecked Sendable {
    private let lock = NSLock()
    private let process = Process()
    private var cancelled = false
    private var timedOut = false
    private var launched = false
    private var finished = false

    var wasLaunched: Bool { lock.withLock { launched } }

    func cancel() {
        lock.withLock {
            guard !finished else { return }
            cancelled = true
            if launched && process.isRunning { process.terminate() }
        }
    }

    func run() -> Result<Void, Error> {
        let errorPipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = errorPipe
        let timeout = DispatchWorkItem { [weak self] in self?.expire() }
        defer {
            timeout.cancel()
            try? errorPipe.fileHandleForReading.close()
            try? errorPipe.fileHandleForWriting.close()
            lock.withLock { finished = true }
        }
        do {
            try lock.withLock {
                guard !cancelled else { throw DisplaySleepError.cancelled }
                try process.run()
                launched = true
            }
        } catch {
            return .failure(error as? DisplaySleepError ?? DisplaySleepError.launch(String(error.localizedDescription.prefix(512))))
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 8, execute: timeout)
        // Close the parent's writer. The child retains its duplicated descriptor.
        try? errorPipe.fileHandleForWriting.close()
        var diagnostic = Data()
        do {
            while let data = try errorPipe.fileHandleForReading.read(upToCount: 1024), !data.isEmpty {
                // Continue draining to avoid pipe deadlock, retain at most 4 KiB.
                if diagnostic.count < 4096 { diagnostic.append(data.prefix(4096 - diagnostic.count)) }
            }
        } catch {
            cancel()
        }
        process.waitUntilExit()
        let state = lock.withLock { (cancelled, timedOut) }
        if state.1 { return .failure(DisplaySleepError.timedOut) }
        if state.0 { return .failure(DisplaySleepError.cancelled) }
        guard process.terminationReason == .exit && process.terminationStatus == 0 else {
            let text = String(decoding: diagnostic, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(DisplaySleepError.command(process.terminationStatus, text))
        }
        return .success(())
    }

    private func expire() {
        lock.withLock {
            guard !finished else { return }
            timedOut = true
            cancelled = true
            if launched && process.isRunning { process.terminate() }
        }
    }
}
