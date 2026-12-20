import Combine
import Foundation
import ScreenCore

/// Asks for the brightness-key listener only while the store says that no
/// screen shows an image, plus the tail of RecoveryKeyListening. With a screen
/// visible there is no event tap, and so no macOS privacy indicator.
@MainActor final class RecoveryKeyListeningController {
    private let store: DisplayStore
    private let now: () -> TimeInterval
    private let setListening: (Bool) -> Void
    private var policy = RecoveryKeyListening()
    private var observer: AnyCancellable?
    private var timer: Timer?
    private var updateQueued = false

    init(store: DisplayStore, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         setListening: @escaping (Bool) -> Void) {
        self.store = store
        self.now = now
        self.setListening = setListening
        observer = store.objectWillChange.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.queueUpdate() }
        }
        update()
    }

    deinit { timer?.invalidate() }

    /// `objectWillChange` fires before the value changes. Read the store on the
    /// next pass of the main run loop, which also runs during AppKit tracking.
    private func queueUpdate() {
        guard !updateQueued else { return }
        updateQueued = true
        RunLoop.main.perform(inModes: [.common, .default, .eventTracking]) { [weak self] in
            MainActor.assumeIsolated { self?.update() }
        }
    }

    func update() {
        updateQueued = false
        timer?.invalidate()
        timer = nil
        let decision = policy.update(allScreensOff: store.allScreensOff, now: now())
        if let delay = decision.recheckAfter {
            let timer = Timer(timeInterval: max(0.05, delay), repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.update() }
            }
            self.timer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        setListening(decision.listen)
    }
}
