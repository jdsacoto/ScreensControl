import AppKit
import ScreenHardware

@MainActor final class BlackoutController {
    var onRestore: ((UInt32) -> Void)?
    private var windows: [UInt32: NSWindow] = [:]
    private var timers: [UInt32: Timer] = [:]
    private var generations: [UInt32: UUID] = [:]

    func show(_ id: UInt32, identity: String, recoveryTimeout: TimeInterval?) -> Bool {
        guard DisplayIdentity.current(id) == identity,
              let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id }) else { return false }
        restore(id)
        let generation = UUID()
        generations[id] = generation
        let window = BlackoutWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.title = "Pantalla en negro"
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        window.setFrame(screen.frame, display: true)
        let view = RecoveryView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.recoverySeconds = recoveryTimeout.map { Int($0) }
        view.restore = { [weak self] in self?.restore(id) }
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        windows[id] = window
        if let timeout = recoveryTimeout {
            let timer = Timer(timeInterval: timeout, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.generations[id] == generation else { return }
                    self.restore(id)
                }
            }
            timers[id] = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        return true
    }

    func restore(_ id: UInt32) {
        generations.removeValue(forKey: id)
        timers.removeValue(forKey: id)?.invalidate()
        windows.removeValue(forKey: id)?.close()
        onRestore?(id)
    }
    func restoreAll() { for id in Array(windows.keys) { restore(id) } }
}

private final class BlackoutWindow: NSWindow { override var canBecomeKey: Bool { true } }

private final class RecoveryView: NSView {
    var restore: (() -> Void)?
    var recoverySeconds: Int?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { restore?() }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { restore?() } else { super.keyDown(with: event) }
    }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.setFill(); bounds.fill()
        let text = recoverySeconds.map { "Clic o Escape para reactivar · recuperación automática en \($0) s" }
            ?? "Clic o Escape para reactivar · también puedes usar ⌃⌥⌘R"
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 0.42, alpha: 1)]
        let size = (text as NSString).size(withAttributes: attributes)
        (text as NSString).draw(at: NSPoint(x: (bounds.width - size.width) / 2, y: 48), withAttributes: attributes)
    }
}
