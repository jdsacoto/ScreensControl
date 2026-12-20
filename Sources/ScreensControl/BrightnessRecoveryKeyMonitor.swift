import AppKit
import CoreGraphics
import Foundation
import ScreenCore

/// Passive observation of three distinct brightness-up presses in two seconds.
/// Requires Input Monitoring permission. A tap can be unavailable or receive no
/// events during Secure Input, the lock screen, another login session, or when a
/// keyboard sends ordinary F2 instead of the system brightness media event.
/// It neither consumes/modifies events nor registers or records other keys.
///
/// The tap exists only while the app wants the key observed: macOS shows its
/// "keyboard and mouse" privacy indicator for as long as a tap exists, so the
/// rest of the time there is none (see RecoveryKeyListening).
@MainActor final class BrightnessRecoveryKeyMonitor {
    enum Status: Equatable {
        case inactive
        case permissionRequired
        /// Permission granted; no tap because a screen is showing an image.
        case standby
        case active
        case unavailable
    }

    var onRecovery: (() -> Void)?
    var onStatusChange: ((Status) -> Void)?
    private(set) var status: Status = .inactive {
        didSet { if status != oldValue { onStatusChange?(status) } }
    }

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var sequence = BrightnessRecoverySequence()
    private var queuedRecovery: UUID?
    private var wanted = false
    /// The last attempt to create or re-enable the tap failed. Kept while
    /// there is no tap, so the app can say so once a screen is visible again.
    private var creationFailed = false

    /// Called when the screens go off or come back (see RecoveryKeyListening).
    func setWanted(_ wanted: Bool) {
        guard wanted != self.wanted else { return }
        self.wanted = wanted
        refresh()
    }

    /// Re-reads the permission and creates or removes the tap as wanted. This
    /// does not prompt unless the caller explicitly requests permission.
    /// `verify` proves that a tap can be created even when none is wanted, by
    /// creating one and removing it at once: use it for an explicit user action.
    /// One session tap receives both our foreground events and background events,
    /// so there is no second NSEvent monitor that could count one press twice.
    func refresh(requestPermission: Bool = false, verify: Bool = false) {
        var allowed = CGPreflightListenEventAccess()
        if !allowed && requestPermission {
            _ = CGRequestListenEventAccess()
            allowed = CGPreflightListenEventAccess()
        }
        guard allowed else {
            tearDown()
            creationFailed = false
            status = .permissionRequired
            return
        }
        guard wanted else {
            tearDown()
            if verify {
                creationFailed = !createTap()
                tearDown()
            }
            status = creationFailed ? .unavailable : .standby
            return
        }
        if let tap {
            // Waking the screen or activating the app must not erase the first
            // press of a recovery sequence already observed in the background.
            if CGEvent.tapIsEnabled(tap: tap) { status = .active; return }
            sequence.cancel()
            queuedRecovery = nil
            CGEvent.tapEnable(tap: tap, enable: true)
            creationFailed = !CGEvent.tapIsEnabled(tap: tap)
            status = creationFailed ? .unavailable : .active
            return
        }
        creationFailed = !createTap()
        status = creationFailed ? .unavailable : .active
    }

    private func createTap() -> Bool {
        // NX_SYSDEFINED is raw event type 14, not a regular keyDown/keyUp.
        let mask = CGEventMask(1) << 14
        guard let newTap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: Self.callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        guard let newSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, newTap, 0) else {
            CFMachPortInvalidate(newTap)
            return false
        }
        tap = newTap
        source = newSource
        CFRunLoopAddSource(CFRunLoopGetMain(), newSource, .commonModes)
        CGEvent.tapEnable(tap: newTap, enable: true)
        if CGEvent.tapIsEnabled(tap: newTap) { return true }
        tearDown()
        return false
    }

    func stop() {
        wanted = false
        tearDown()
        status = .inactive
    }

    static func openInputMonitoringSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") else { return }
        NSWorkspace.shared.open(url)
    }

    deinit {
        // AppDelegate owns this object strongly. Invalidate the port before its
        // unretained callback context can outlive the owner; no retain cycle.
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
    }

    private func tearDown() {
        sequence.cancel()
        queuedRecovery = nil
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        tap = nil
        source = nil
    }

    /// The C callback only parses the one media key and advances a small value
    /// type. The source is registered solely on the main run loop in common modes.
    private static let callback: CGEventTapCallBack = { _, type, event, context in
        if let context {
            let owner = Unmanaged<BrightnessRecoveryKeyMonitor>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { owner.receive(type: type, event: event) }
        }
        // A listenOnly tap is passive; always pass the original event unchanged.
        return Unmanaged.passUnretained(event)
    }

    private func receive(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            sequence.cancel()
            queuedRecovery = nil
            guard let tap else { return }
            // Permission can be revoked after startup. Never prompt from a tap.
            guard CGPreflightListenEventAccess() else {
                tearDown()
                status = .permissionRequired
                return
            }
            CGEvent.tapEnable(tap: tap, enable: true)
            if !CGEvent.tapIsEnabled(tap: tap) { tearDown(); creationFailed = true; status = .unavailable }
            return
        }
        guard status == .active, type.rawValue == 14,
              let cocoaEvent = NSEvent(cgEvent: event), cocoaEvent.type == .systemDefined,
              let keyEvent = BrightnessMediaKeyEvent.decode(subtype: cocoaEvent.subtype.rawValue, data1: cocoaEvent.data1) else { return }
        switch keyEvent {
        case .down(let repeated):
            if sequence.keyDown(at: ProcessInfo.processInfo.systemUptime, isRepeat: repeated) { enqueueRecovery() }
        case .up: sequence.keyUp()
        }
    }

    private func enqueueRecovery() {
        guard queuedRecovery == nil else { return }
        let token = UUID()
        queuedRecovery = token
        // Recovery can call IOKit and update windows. Keep it out of the event-tap
        // callback, and run during AppKit tracking as well as the default mode.
        RunLoop.main.perform(inModes: [.common, .default, .eventTracking]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.status == .active, self.queuedRecovery == token else { return }
                self.queuedRecovery = nil
                self.onRecovery?()
            }
        }
        CFRunLoopWakeUp(CFRunLoopGetMain())
    }
}
