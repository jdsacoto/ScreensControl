import AppKit
import SwiftUI
import Carbon

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    static var shared: AppDelegate?
    let store = DisplayStore(demo: CommandLine.arguments.contains("--demo"))
    let loginItem = LoginItemController(demo: CommandLine.arguments.contains("--demo"))
    let lidAwake = LidAwakeController(demo: CommandLine.arguments.contains("--demo"))
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var quickControls: NSPopover?
    private var disconnectNotice: DisconnectTrialPanelController?
    private var hotKeys: [EventHotKeyRef] = []
    private var eventHandler: EventHandlerRef?
    private var didRegisterHotKeys = false
    private var displayObserver: NSObjectProtocol?
    private var wakeObservers: [NSObjectProtocol] = []
    private var topologyTimer: Timer?
    private let brightnessRecovery = BrightnessRecoveryKeyMonitor()
    private var recoveryListening: RecoveryKeyListeningController?
    private var terminationInProgress = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Self.shared = self
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem?.button?.image = NSImage(systemSymbolName: "sun.max", accessibilityDescription: "ScreensControl")
        statusItem?.button?.setAccessibilityLabel("Controles rápidos de ScreensControl")
        statusItem?.button?.setAccessibilityIdentifier("screenscontrol-quick-controls")
        statusItem?.button?.target = self
        statusItem?.button?.action = #selector(toggleQuickControls)
        disconnectNotice = DisconnectTrialPanelController(store: store)
        store.start()
        loginItem.refresh()
        registerHotKeys()
        configureBrightnessRecovery()
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.disconnectNotice?.update()
                self.topologyTimer?.invalidate()
                let timer = Timer(timeInterval: 0.25, repeats: false) { [weak self] _ in
                    MainActor.assumeIsolated { self?.store.handleDisplayTopologyChange() }
                }
                self.topologyTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        }
        wakeObservers = [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification].map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.store.handleWake() }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationDidBecomeActive(_ notification: Notification) {
        brightnessRecovery.refresh()
        loginItem.refresh()
        lidAwake.refresh()
    }

    func applicationWillTerminate(_ notification: Notification) {
        brightnessRecovery.stop()
        lidAwake.shutdown()
        topologyTimer?.invalidate()
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        for observer in wakeObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        for hotKey in hotKeys { UnregisterEventHotKey(hotKey) }
        if let eventHandler { RemoveEventHandler(eventHandler) }
    }

    private func configureBrightnessRecovery() {
        brightnessRecovery.onRecovery = { [weak self] in self?.store.emergencyRecoverDisplays() }
        brightnessRecovery.onStatusChange = { [weak self] status in self?.store.brightnessRecoveryStatus = status }
        // An explicit request also proves, once, that the listener can be created.
        store.onEnableBrightnessRecovery = { [weak self] in self?.brightnessRecovery.refresh(requestPermission: true, verify: true) }
        brightnessRecovery.refresh()
        store.brightnessRecoveryStatus = brightnessRecovery.status
        // The key is observed only while no screen shows an image.
        recoveryListening = RecoveryKeyListeningController(store: store) { [weak self] listen in
            self?.brightnessRecovery.setWanted(listen)
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openWindow(); return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !terminationInProgress else { return .terminateLater }
        terminationInProgress = true
        // Restoration stays on the hardware queue. A slow monitor must never
        // block the main run loop, including the recovery keys and window events.
        store.shutdown { [weak self] success in
            if success {
                self?.terminationInProgress = false
                sender.reply(toApplicationShouldTerminate: true)
            }
            else {
                let alert = NSAlert()
                alert.messageText = "No se pudo restaurar todo"
                alert.informativeText = "Un monitor puede estar apagado o desconectado. Puedes salir o encenderlo y reintentar la restauración."
                alert.addButton(withTitle: "Reintentar después")
                alert.addButton(withTitle: "Salir igualmente")
                let shouldTerminate = alert.runModal() == .alertSecondButtonReturn
                if !shouldTerminate { self?.store.cancelShutdown() }
                self?.terminationInProgress = false
                sender.reply(toApplicationShouldTerminate: shouldTerminate)
            }
        }
        return .terminateLater
    }

    @objc func openWindow() {
        quickControls?.close()
        // Create no main window during startup. A retained AppKit window avoids
        // SwiftUI Window's automatic first presentation on macOS 13 and 14.
        if mainWindow == nil {
            let controller = NSHostingController(rootView: ContentView().environmentObject(store).environmentObject(loginItem).environmentObject(lidAwake))
            let window = NSWindow(contentViewController: controller)
            window.identifier = NSUserInterfaceItemIdentifier("main")
            window.title = "ScreensControl"
            window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.isRestorable = false
            window.contentMinSize = NSSize(width: 950, height: 730)
            window.setContentSize(NSSize(width: 1040, height: 850))
            window.center()
            mainWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        mainWindow?.makeKeyAndOrderFront(nil)
    }
    @objc func restoreAll() { store.restore() }
    @objc func quit() { NSApp.terminate(nil) }

    @objc func toggleQuickControls() {
        guard let button = statusItem?.button else { return }
        if quickControls?.isShown == true { quickControls?.close(); return }
        let popover = quickControls ?? NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 380, height: 640)
        popover.contentViewController = NSHostingController(rootView:
            QuickControlsView(openApp: { [weak self] in self?.openWindow() },
                              quitApp: { [weak self] in self?.quit() }).environmentObject(store).environmentObject(loginItem).environmentObject(lidAwake))
        quickControls = popover
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    static func openDemo() {
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = ["--demo"]
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config)
    }

    private func registerHotKeys() {
        guard !didRegisterHotKeys else { return }
        didRegisterHotKeys = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let number = id.id
            Task { @MainActor in
                switch number {
                case 1: AppDelegate.shared?.store.emergencyRecoverDisplays()
                case 2: AppDelegate.shared?.store.adjustSelectedBrightness(-0.05)
                case 3: AppDelegate.shared?.store.adjustSelectedBrightness(0.05)
                case 4: AppDelegate.shared?.store.toggleBuiltInDisconnect()
                case 5: AppDelegate.shared?.store.toggleExternalDisconnect()
                default: break
                }
            }
            return noErr
        }, 1, &spec, nil, &eventHandler)
        var keys: [(UInt32, Int)] = [(1, kVK_ANSI_R), (2, kVK_ANSI_Minus), (3, kVK_ANSI_Equal), (4, kVK_ANSI_D)]
        if store.allowExternalDisconnect { keys.append((5, kVK_ANSI_E)) }
        for (id, key) in keys {
            var ref: EventHotKeyRef?
            let result = RegisterEventHotKey(UInt32(key), UInt32(controlKey | optionKey | cmdKey), EventHotKeyID(signature: 0x5343524E, id: id), GetApplicationEventTarget(), 0, &ref)
            if result == noErr, let ref { hotKeys.append(ref) }
            else { store.error = "No se pudo registrar un atajo global. Usa Restaurar todo en la barra de menú." }
        }
    }
}
