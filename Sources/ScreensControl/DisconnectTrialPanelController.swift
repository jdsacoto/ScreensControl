import AppKit
import Combine
import ScreenCore
import ScreenHardware

@MainActor final class DisconnectTrialPanelController: NSObject {
    private let heading = NSTextField(labelWithString: "")
    private let store: DisplayStore
    private var subscription: AnyCancellable?
    private var panel: NSPanel?
    private let countdown = NSTextField(labelWithString: "")
    private let keep = NSButton(title: "Conservar", target: nil, action: nil)
    private let reconnect = NSButton(title: "Reconectar ahora", target: nil, action: nil)

    init(store: DisplayStore) {
        self.store = store
        super.init()
        // @Published emits before assignment. Read the complete current state on
        // the next main-queue turn, including changes from the same operation.
        subscription = store.$disconnectTrialSeconds
            .combineLatest(store.$displays, store.$shuttingDown, store.$displaysSleepEnabled)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.update() }
    }

    func update() {
        let seconds = store.disconnectTrialSeconds
        let screens = seconds == nil ? [] : visibleScreens()
        guard let notice = DisconnectTrialNotice.presentation(disconnectTrialSeconds: seconds, screens: screens,
                                                              allowBuiltIn: !store.disconnectedIsBuiltIn) else {
            if let panel, panel.isVisible { panel.orderOut(nil) }
            return
        }
        let window = panel ?? makePanel(frame: notice.frame)
        panel = window
        let title = store.disconnectedTitle
        heading.stringValue = title
        window.title = title
        window.setAccessibilityLabel(title)
        countdown.stringValue = notice.countdownText
        keep.isEnabled = seconds != 0 && !store.shuttingDown
        reconnect.isEnabled = !store.shuttingDown
        if window.frame != notice.frame { window.setFrame(notice.frame, display: true) }
        if !window.isVisible {
            window.orderFrontRegardless()
            NSAccessibility.post(element: NSApplication.shared, notification: .announcementRequested, userInfo: [
                .announcement: "\(title). \(notice.countdownText). Conservar o Reconectar ahora.",
                .priority: NSAccessibilityPriorityLevel.high.rawValue
            ])
        }
    }

    private func visibleScreens() -> [DisconnectTrialNotice.Screen] {
        let eligible = store.visibleDisconnectExternalIDs
        guard !store.displaysSleepEnabled, !eligible.isEmpty else { return [] }
        // The first NSScreen owns the menu bar. NSScreen.main follows keyboard focus.
        let desktops = NSScreen.screens.enumerated().compactMap { index, screen -> DisconnectTrialNotice.Screen? in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                  store.demo || eligible.contains(id) else { return nil }
            let kind = DisplayKind.current(id)
            guard kind != .placeholder else { return nil }
            return .init(id: id, isBuiltIn: kind == .builtIn,
                         visibleFrame: screen.visibleFrame, isMain: index == 0)
        }
        // A MacBook alone can still preview the simulated external on its desktop.
        if store.demo, desktops.allSatisfy(\.isBuiltIn), let host = desktops.first, let demoID = eligible.min() {
            return [.init(id: demoID, isBuiltIn: false, visibleFrame: host.visibleFrame, isMain: true)]
        }
        return desktops
    }

    private func makePanel(frame: CGRect) -> NSPanel {
        let window = NSPanel(contentRect: frame, styleMask: [.nonactivatingPanel, .titled, .fullSizeContentView],
                             backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.setAccessibilityIdentifier("screenscontrol-disconnect-trial")
        window.isFloatingPanel = true
        window.level = .floating
        window.becomesKeyOnlyIfNeeded = true
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        window.isExcludedFromWindowsMenu = true
        window.isRestorable = false
        window.isMovable = false
        window.animationBehavior = .none

        let title = heading
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.lineBreakMode = .byTruncatingMiddle
        countdown.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        let shortcut = NSTextField(labelWithString: "⌃⌥⌘D reconecta")
        shortcut.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        shortcut.textColor = .secondaryLabelColor
        keep.target = self
        keep.action = #selector(confirmDisconnect)
        keep.setAccessibilityLabel(keep.title)
        keep.setAccessibilityIdentifier("screenscontrol-disconnect-keep")
        keep.keyEquivalent = "\r"
        reconnect.target = self
        reconnect.action = #selector(reconnectNow)
        reconnect.setAccessibilityLabel(reconnect.title)
        reconnect.setAccessibilityIdentifier("screenscontrol-disconnect-reconnect")
        let buttons = NSStackView(views: [reconnect, keep])
        let stack = NSStackView(views: [title, countdown, buttons, shortcut])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        window.contentView = content
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -20),
            stack.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        window.defaultButtonCell = keep.cell as? NSButtonCell
        return window
    }

    @objc private func confirmDisconnect() { store.confirmBuiltInDisconnect() }
    @objc private func reconnectNow() { store.setBuiltInDisconnected(false) }
}
