import SwiftUI
import AppKit
import ScreenHardware

struct ScreensControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        // Settings does not present a startup window on macOS 13. The delegate
        // owns the status item and creates the controls window only on request.
        Settings { EmptyView() }
        .commands {
            CommandGroup(replacing: .appSettings) { }
            CommandGroup(after: .appInfo) {
                Button("Abrir ScreensControl") { appDelegate.openWindow() }
                Button("Recuperar imagen de emergencia") { appDelegate.store.emergencyRecoverDisplays() }.keyboardShortcut("r", modifiers: [.control, .option, .command])
                Button("Alternar desconexión de la pantalla integrada") { appDelegate.store.toggleBuiltInDisconnect() }
                    .keyboardShortcut("d", modifiers: [.control, .option, .command])
                Button("Abrir demostración sin hardware") { AppDelegate.openDemo() }
                Button("Mostrar controles rápidos") { appDelegate.toggleQuickControls() }
            }
        }
    }
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--display-guard") {
    exit(DisplayGuard.runStandardIO(arguments: arguments))
} else if arguments.contains("--ddc-worker") {
    guard arguments == ["--ddc-worker"] else { exit(64) }
    exit(DDCWorker.runStandardIO())
} else if arguments.contains("--diagnose") {
    // Read-only: never apply gamma, brightness or DDC writes in diagnostics.
    let hardware = DisplayHardware(persistenceEnabled: false)
    // Avoid NSScreen here: registering an AppKit GUI process can abort when a
    // signed .app executable is run from a restricted/headless terminal session.
    var count: UInt32 = 0
    var enumeration = CGGetOnlineDisplayList(0, nil, &count)
    var ids: [CGDirectDisplayID] = []
    if enumeration == .success && count > 0 {
        ids = Array(repeating: 0, count: Int(count))
        var actual: UInt32 = 0
        enumeration = CGGetOnlineDisplayList(count, &ids, &actual)
        ids = enumeration == .success ? Array(ids.prefix(Int(actual))) : []
    }
    let screens: [[String: Any]] = ids.map { id in
        let builtIn = CGDisplayIsBuiltin(id) != 0
        let display = DisplayDiagnostics(id: id, builtIn: builtIn, vendor: CGDisplayVendorNumber(id),
            model: CGDisplayModelNumber(id), serial: CGDisplaySerialNumber(id),
            pixelWidth: CGDisplayPixelsWide(id), pixelHeight: CGDisplayPixelsHigh(id),
            physicalSizeMM: CGDisplayScreenSize(id))
        return display.report {
            let probe = hardware.probe(id, builtIn: builtIn)
            return ["backend": probe.backend.rawValue, "brightness": probe.brightness, "gamma": probe.gamma,
                    "contrast": probe.contrast != nil, "volume": probe.volume != nil,
                    "input": probe.input != nil, "power": probe.power != nil]
        }
    }
    let report: [String: Any] = ["app": "ScreensControl", "version": "0.8.3", "build": 13, "readOnly": true,
                                "builtInDisconnect": CoreGraphicsConnectionBackend().isAvailable,
                                "macOS": ProcessInfo.processInfo.operatingSystemVersionString, "displayEnumeration": enumeration.rawValue, "displays": screens]
    if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]), let text = String(data: data, encoding: .utf8) { print(text) }
} else {
    ScreensControlApp.main()
}
