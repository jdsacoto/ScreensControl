import AppKit
import Combine
import CoreGraphics
import ScreenCore
import ScreenHardware

struct DisplayItem: Identifiable, Sendable {
    let id: UInt32
    let stableID: String
    var name: String
    let builtIn: Bool
    let isMain: Bool
    let resolution: String
    var backend: BrightnessBackend
    var gammaSupported: Bool
    var settings: DisplaySettings
    var contrast: Double?
    var contrastMax: UInt16 = 100
    var volume: Double?
    var volumeMax: UInt16 = 100
    var input: UInt16?
    var powerSupported: Bool = false
    var powerState: UInt16? = nil
    var blackedOut = false
    var blackoutHasTimeout = false
    var suspended = false
    var disconnected = false
}

@MainActor final class DisplayStore: ObservableObject {
    @Published var displays: [DisplayItem] = []
    @Published var selectedID: UInt32?
    @Published var loading = false
    @Published var restoring = false
    @Published var status = "Listo para detectar tus pantallas"
    @Published var error: String?
    @Published var syncEnabled = false
    @Published var displaysSleepEnabled = false
    @Published var recoveryCycles = 0
    @Published private(set) var externalMonitorNames: [String] = []
    @Published var brightnessRecoveryStatus: BrightnessRecoveryKeyMonitor.Status = .inactive
    @Published private(set) var pendingRecovery: PendingDisplayRecovery?
    @Published private(set) var checkingRecovery = true
    @Published private(set) var darkAdjustmentNames: [String] = []
    @Published private(set) var shuttingDown = false
    @Published private(set) var safetyRecoveryInProgress = false
    var onEnableBrightnessRecovery: (() -> Void)?
    @Published var presets: [DisplayPreset] = BuiltInPresets.all
    @Published private var presetSelection = PresetSelection()
    let demo: Bool
    private let session: HardwareSession
    private let topology: DisplayConnectionBackend
    private let drawableDisplays: () -> [DisplayItem]
    private var pending: [String: Timer] = [:]
    private struct ControlRequest: Sendable {
        let id: UInt32
        let identity: String
        let control: String
        let revision: UUID
        let interval: TimeInterval
        let values: [String: Double]
        let operation: @Sendable (DisplayHardware) -> Bool
    }
    private var buffers: [String: LatestValueBuffer<ControlRequest>] = [:]
    private var lastStarted: [String: TimeInterval] = [:]
    private var revisions: [String: UUID] = [:]
    private var syncTimer: Timer?
    private var syncInFlight = false
    private var lastSourceBrightness: Double?
    private var refreshGeneration = UUID()
    private var refreshPending = false
    private var refreshPendingClearsError = true
    private var started = false
    private let defaults: UserDefaults
    var blackout = BlackoutController()
    private let displaySleep: DisplaySleepController
    private var sleepRequestID = UUID()
    private var externalDisplayRecovery = ExternalDisplayRecoverySequence()
    private var recoveryExpiry: Timer?
    private var emergencyRecoveryPending = false
    private struct DarkRecord {
        let identity: String
        let preview: DarkAdjustmentPreview
        var retryAfter: TimeInterval?
        var isReverting = false
    }
    private var darkAdjustments: [UInt32: DarkRecord] = [:]
    private var darkAdjustmentTimer: Timer?

    @Published private var connectionAvailable = false
    @Published private var disconnectRequest: Progress?
    @Published private var reconnecting = false
    @Published private var connectionRecord: BuiltInDisconnectRecord?
    @Published private var markerReadError: String?
    @Published private(set) var disconnectTrialSeconds: Int?
    private var trial: BuiltInDisconnectTrial
    private var connectionTimer: Timer?
    private let connectionNow: () -> TimeInterval
    private var nextExternalCheck: TimeInterval = 0
    private var guardCheckPending = false
    private var reconnectRetryAt: TimeInterval?
    private var markerRetryDelay: TimeInterval = 2
    private var reconnectCompletions: [(Bool) -> Void] = []
    /// The disabled display as it was while connected, whichever kind it is.
    private var disconnectedSnapshot: DisplayItem?
    private var pendingTarget: (id: UInt32, builtIn: Bool)?
    private var externalIDsBeforeConfiguration: Set<String>?
    @Published private(set) var externalReconnectFailed = false
    /// Turns a disabled external monitor back on at the first input after a pause.
    @Published var wakeOnInputEnabled = false {
        didSet {
            guard wakeOnInputEnabled != oldValue else { return }
            if !demo { defaults.set(wakeOnInputEnabled, forKey: "wakeOnInput") }
            inputWake.reset()
        }
    }
    private var inputWake = InputWake()
    /// Off in the app. In the physical test of 6 December 2026 the external
    /// monitor (Samsung LC34G55T) lost its signal and did not light up again
    /// until its power supply was unplugged. Only simulated tests turn this on.
    let allowExternalDisconnect: Bool
    private let inputIdle: () -> TimeInterval

    var controlsBlocked: Bool { disconnectRequest != nil || reconnecting || restoring || checkingRecovery || pendingRecovery != nil || shuttingDown || safetyRecoveryInProgress }

    var selected: DisplayItem? { displays.first { $0.id == selectedID } }
    var visibleCount: Int {
        let connected = demo ? Set(displays.map(\.id)) : Set(NSScreen.screens.compactMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value })
        return displays.filter {
            !$0.disconnected && !$0.blackedOut && !$0.suspended && connected.contains($0.id) && topology.kind($0.id) != .placeholder
        }.count
    }
    var hasSyncSource: Bool { displays.contains { $0.builtIn && !$0.disconnected && $0.backend == .apple } }
    /// No screen shows an image, as far as the app knows: the screens-off mode
    /// is on, or every screen is blacked out, suspended, disconnected or in a
    /// dark adjustment. The brightness recovery key is observed only then.
    var allScreensOff: Bool {
        let screens = displays.filter { $0.disconnected || topology.kind($0.id) != .placeholder }.map { display in
            RecoveryKeyListening.Screen(
                blackedOut: display.blackedOut,
                suspended: display.suspended || (2...5).contains(display.powerState ?? 1),
                disconnected: display.disconnected,
                darkAdjusted: darkAdjustments[display.id]?.identity == display.stableID)
        }
        return RecoveryKeyListening.allScreensOff(sleepModeOn: displaysSleepEnabled, screens: screens)
    }
    var externalMonitorSummary: String {
        externalMonitorNames.isEmpty ? "Ningún monitor externo conectado" : externalMonitorNames.joined(separator: "\n")
    }

    init(demo: Bool, trial: BuiltInDisconnectTrial = BuiltInDisconnectTrial(),
         topology: DisplayConnectionBackend? = nil, drawableDisplays: (() -> [DisplayItem])? = nil,
         connection: DisplayConnectionController? = nil,
         connectionNow: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         inputIdle: (() -> TimeInterval)? = nil, allowExternalDisconnect: Bool = false) {
        self.demo = demo
        self.allowExternalDisconnect = allowExternalDisconnect
        // Read-only: seconds since any keyboard, trackpad or mouse event.
        self.inputIdle = inputIdle ?? {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        }
        self.trial = trial
        self.topology = topology ?? (demo ? DisplayConnectionController.makeDemoBackend() : CoreGraphicsConnectionBackend())
        self.drawableDisplays = drawableDisplays ?? { demo ? Self.demoDisplays : Self.systemDrawableDisplays() }
        self.connectionNow = connectionNow
        displaySleep = DisplaySleepController(observeSystemSleep: !demo)
        session = HardwareSession(persistenceEnabled: !demo, connection: connection)
        checkingRecovery = !demo
        defaults = demo ? UserDefaults(suiteName: "app.screenscontrol.demo")! : .standard
        wakeOnInputEnabled = !demo && defaults.bool(forKey: "wakeOnInput")
        if let data = defaults.data(forKey: "customPresets"),
           let saved = try? JSONDecoder().decode([DisplayPreset].self, from: data) {
            presets += saved.map { DisplayPreset(id: $0.id, name: $0.name, settings: $0.settings.normalized()) }
        }
        blackout.onRestore = { [weak self] id in
            guard let self, let i = self.index(id) else { return }
            self.displays[i].blackedOut = false
            self.displays[i].blackoutHasTimeout = false
            self.status = "Pantalla reactivada"
        }
        displaySleep.onWake = { [weak self] in
            guard let self else { return }
            self.sleepRequestID = UUID()
            self.displaysSleepEnabled = false
            self.status = "Pantallas reactivadas · el Mac vuelve a su reposo normal"
            // A first external-monitor reconnection can wake macOS. Keep the second-cycle
            // recovery armed briefly so it can still clear stuck display state.
            if self.connectionRecord == nil { self.expireExternalRecoveryAfterWake() }
        }
    }

    func start() {
        guard !started else { return }
        started = true
        session.performConnection { [weak self] connection, hardware in
            let recovery = hardware.pendingRecovery
            let mustRecover = BuiltInDisconnectPolicy.requiresReconnect(.startup,
                hasMarker: connection.record != nil || connection.markerReadError != nil, hasOnlineExternal: false)
            // A new session already shows every monitor. An external that can
            // no longer be enabled must not leave a marker that blocks the app.
            let recovered = !mustRecover || connection.reconnect() || connection.forgetExternal()
            let state = ConnectionState(connection)
            DispatchQueue.main.async {
                guard let self else { return }
                self.pendingRecovery = recovery
                self.checkingRecovery = false
                self.applyConnectionState(state, success: recovered)
                self.refresh(clearError: recovered && state.markerReadError == nil)
            }
        }
        syncTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollSync() }
        }
    }

    func index(_ id: UInt32) -> Int? { displays.firstIndex { $0.id == id } }

    func enableBrightnessRecovery() { onEnableBrightnessRecovery?() }
    /// The password prompt after display sleep is a macOS security setting.
    /// The app only opens its pane; the user decides there.
    func openLockScreenSettings() {
        guard !demo, let url = URL(string: "x-apple.systempreferences:com.apple.Lock-Screen-Settings.extension") else { return }
        NSWorkspace.shared.open(url)
    }
    func openBrightnessRecoverySettings() { BrightnessRecoveryKeyMonitor.openInputMonitoringSettings() }

    func emergencyRecoverDisplays() {
        // Wake unconditionally: the first press may already have awakened macOS,
        // even though a stuck overlay or zero-brightness panel still needs rescue.
        disconnectRequest?.cancel()
        setDisplaysSleepEnabled(false)
        blackout.restoreAll()
        if pendingRecovery != nil { recoverPreviousSession(); return }
        restore(ensureVisible: true)
    }

    func setDisplaysSleepEnabled(_ enabled: Bool) {
        if !enabled {
            sleepRequestID = UUID()
            displaysSleepEnabled = false
            if !demo { displaySleep.wakeDisplays() }
            if connectionRecord == nil { resetExternalDisplayRecovery() }
            status = "Pantallas reactivadas"
            return
        }
        guard !controlsBlocked, !displaysSleepEnabled else { return }
        for timer in pending.values { timer.invalidate() }
        pending.removeAll(); revisions.removeAll()
        for key in Array(buffers.keys) { buffers[key]?.cancelPending() }
        revertDarkAdjustments()
        syncEnabled = false
        blackout.restoreAll()
        recoveryExpiry?.invalidate()
        recoveryExpiry = nil
        externalDisplayRecovery.arm(connectedExternalIDs: currentExternalIDs())
        recoveryCycles = 0
        displaysSleepEnabled = true
        if demo { status = "Demostración · pantallas apagadas con Mac activo"; return }
        let requestID = UUID()
        sleepRequestID = requestID
        status = "Las pantallas se apagarán en 2 s · el Mac seguirá activo"
        displaySleep.sleepDisplays { [weak self] result in
            guard let self, self.sleepRequestID == requestID else { return }
            switch result {
            case .success:
                self.status = "Pantallas en reposo · Mac activo · teclado/ratón o dos ciclos de monitor externo para recuperar"
            case .failure(let failure):
                self.displaysSleepEnabled = false
                if self.connectionRecord == nil { self.resetExternalDisplayRecovery() }
                self.error = "No se pudieron apagar las pantallas: \(failure.localizedDescription)"
                self.status = "Modo de pantallas apagadas no activado"
            }
        }
    }

    private func currentExternalIDs() -> Set<String> {
        var ids = Set(onlineExternalDisplayIDs().map { topology.identity($0)?.uuidString ?? "external-\($0)" })
        // A monitor this app disabled is still plugged in. Its absence from the
        // online list must not count as a cable cycle of the rescue sequence.
        if let record = connectionRecord, !record.isBuiltIn { ids.insert(record.identity.uuidString) }
        else if let pending = pendingTarget, !pending.builtIn, let identity = disconnectedSnapshot?.stableID { ids.insert(identity) }
        return ids
    }

    private func onlineExternalDisplayIDs() -> [UInt32] {
        // NSScreen only describes drawable screens and may omit a mirror target.
        // Online displays also include mirrored and sleeping physical outputs.
        let online = topology.onlineDisplayIDs() ?? drawableDisplays().map(\.id)
        return ExternalDisplayRecoverySequence.externalIDs(in: online) { id in
            let kind = topology.kind(id)
            guard kind == .external else { return kind }
            // The built-in classification and UUID can momentarily disappear
            // before the old ID leaves the list. A new UUID is a different panel.
            let record = connectionRecord.flatMap { $0.isBuiltIn ? $0 : nil }
            let known = record?.displayID == id ? record?.identity.uuidString :
                displays.first { $0.builtIn && $0.id == id }?.stableID
            guard let known else { return .external }
            if let current = topology.identity(id), current.uuidString != known { return .external }
            return .builtIn
        }
    }

    private func updateExternalMonitorNames(drawable: [DisplayItem]? = nil) {
        let screens = drawable ?? drawableDisplays()
        externalMonitorNames = onlineExternalDisplayIDs().map { id in
            if let screen = screens.first(where: { $0.id == id }) { return screen.name }
            // Reuse a known model name only if the same physical panel remains.
            let identity = topology.identity(id)?.uuidString
            return displays.first { $0.id == id && $0.stableID == identity }?.name ?? "Monitor externo"
        }
    }

    private static func systemDrawableDisplays() -> [DisplayItem] {
        NSScreen.screens.compactMap { screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
            let builtIn = CGDisplayIsBuiltin(id) != 0
            return DisplayItem(id: id, stableID: DisplayIdentity.current(id) ?? "display-\(id)",
                name: displayName(screen.localizedName, builtIn: builtIn), builtIn: builtIn, isMain: CGDisplayIsMain(id) != 0,
                resolution: "\(CGDisplayPixelsWide(id)) × \(CGDisplayPixelsHigh(id))",
                backend: .software, gammaSupported: false, settings: DisplaySettings())
        }
    }

    private static func displayName(_ reportedName: String, builtIn: Bool) -> String {
        let name = reportedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? (builtIn ? "Pantalla del MacBook" : "Monitor externo") : name
    }

    private func expireExternalRecoveryAfterWake() {
        recoveryExpiry?.invalidate()
        let timer = Timer(timeInterval: 120, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.resetExternalDisplayRecovery() }
        }
        recoveryExpiry = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func resetExternalDisplayRecovery() {
        recoveryExpiry?.invalidate()
        recoveryExpiry = nil
        externalDisplayRecovery.reset()
        recoveryCycles = 0
    }

    func handleDisplayTopologyChange() {
        handleDisplayTopologyChange(currentExternalIDs())
    }

    private func handleDisplayTopologyChange(_ externals: Set<String>) {
        updateExternalMonitorNames()
        if externals != externalIDsBeforeConfiguration { blackout.restoreAll() }
        externalIDsBeforeConfiguration = nil
        if externalDisplayRecovery.observe(connectedExternalIDs: externals) {
            emergencyRecoverDisplays()
            status = "Dos ciclos de monitor externo detectados · restauración de emergencia"
            return
        }
        recoveryCycles = externalDisplayRecovery.completedCycles
        reconnectIfNeeded(.topologyChange, externalIDs: externals) { success in
            if !self.displaysSleepEnabled { self.refresh(clearError: success) }
        }
    }

    func handleWake() {
        reconnectIfNeeded(.wake) { self.refresh(clearError: $0) }
    }

    func refresh(clearError: Bool = true) {
        let snapshots = drawableDisplays().filter { topology.kind($0.id) != .placeholder }
        updateExternalMonitorNames(drawable: snapshots)
        displays.removeAll { !$0.disconnected && topology.kind($0.id) == .placeholder }
        guard !loading else {
            refreshPending = true
            refreshPendingClearsError = refreshPendingClearsError && clearError
            return
        }
        if demo {
            let previous = displays
            displays = snapshots.map { item in
                previous.first { $0.id == item.id && $0.stableID == item.stableID } ?? item
            }
            includeDisconnectedDisplay()
            if !displays.contains(where: { $0.id == selectedID }) { selectedID = displays.first?.id }
            status = "Demostración activa · los controles no modifican hardware"
            return
        }
        loading = true
        if clearError { error = nil }
        let generation = UUID()
        refreshGeneration = generation
        session.perform { [weak self] hardware in
            guard let self else { return }
            let items = snapshots.map { snapshot -> DisplayItem in
                let probe = hardware.probe(snapshot.id, builtIn: snapshot.builtIn)
                var item = snapshot
                item.backend = probe.backend
                item.settings.brightness = probe.brightness
                item.gammaSupported = probe.gamma
                item.contrast = probe.contrast.flatMap { $0.maximum > 0 ? Double($0.current) / Double($0.maximum) : nil }
                item.contrastMax = probe.contrast?.maximum ?? 100
                item.volume = probe.volume.flatMap { $0.maximum > 0 ? Double($0.current) / Double($0.maximum) : nil }
                item.volumeMax = probe.volume?.maximum ?? 100
                item.input = probe.input?.current
                item.powerSupported = probe.power != nil
                item.powerState = probe.power?.current
                return item
            }
            DispatchQueue.main.async {
                guard self.refreshGeneration == generation else { return }
                let previous = self.displays
                // The topology may have changed while waiting for a DDC probe.
                let current = items.filter { self.topology.kind($0.id) != .placeholder }
                self.displays = current.map { item in
                    guard let old = previous.first(where: { $0.stableID == item.stableID && $0.id == item.id }) else { return item }
                    var result = item
                    result.settings.softwareDimming = old.settings.softwareDimming
                    result.settings.temperature = old.settings.temperature
                    result.settings.red = old.settings.red
                    result.settings.green = old.settings.green
                    result.settings.blue = old.settings.blue
                    if result.backend == .software { result.settings.brightness = old.settings.brightness }
                    result.blackedOut = old.blackedOut
                    result.blackoutHasTimeout = old.blackoutHasTimeout
                    result.suspended = item.powerState == 1 ? false : old.suspended
                    return result
                }
                self.includeDisconnectedDisplay()
                if !self.displays.contains(where: { $0.id == self.selectedID }) { self.selectedID = self.displays.first?.id }
                self.loading = false
                self.status = current.isEmpty ? "No hay pantallas accesibles en esta sesión de macOS" : "\(current.count) pantalla\(current.count == 1 ? "" : "s") detectada\(current.count == 1 ? "" : "s")"
                if !self.hasSyncSource && self.connectionRecord == nil && self.disconnectRequest == nil { self.syncEnabled = false }
                if self.refreshPending {
                    let clearError = self.refreshPendingClearsError
                    self.refreshPending = false
                    self.refreshPendingClearsError = true
                    self.refresh(clearError: clearError)
                }
            }
        }
    }

    private func schedule(id: UInt32, control: String, operation: @escaping @Sendable (DisplayHardware) -> Bool) {
        guard let display = displays.first(where: { $0.id == id && !$0.disconnected }) else { return }
        let key = "\(id)-\(control)"
        let revision = UUID()
        revisions[key] = revision
        if demo { status = "Vista previa · \(control) actualizado"; return }
        let values = ["brightness": display.settings.brightness, "temperature": display.settings.temperature,
                      "dimming": display.settings.softwareDimming, "red": display.settings.red,
                      "green": display.settings.green, "blue": display.settings.blue,
                      "contrast": display.contrast ?? -1, "volume": display.volume ?? -1]
        ControlTrace.record(event: "requested", control: control, displayID: id, values: values)
        let isDDC = display.backend == .ddc && control != "Color y atenuación"
        let interval: TimeInterval = isDDC ? 0.1 : 1.0 / 30.0
        let request = ControlRequest(id: id, identity: display.stableID, control: control,
                                     revision: revision, interval: interval, values: values, operation: operation)
        buffers[key, default: LatestValueBuffer()].offer(request)
        flushControl(key, interval: interval)
    }

    /// Send a leading update immediately, then keep only the latest slider value.
    /// Completing an old revision still releases the slot and flushes the final value.
    private func flushControl(_ key: String, interval: TimeInterval) {
        guard pending[key] == nil, let buffer = buffers[key], !buffer.isInFlight, buffer.hasPending else { return }
        let delay = ControlCadence.delay(now: ProcessInfo.processInfo.systemUptime,
                                        lastStarted: lastStarted[key], minimumInterval: interval)
        if delay <= 0 { beginControl(key); return }
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self, self.pending[key] === timer else { return }
                self.pending.removeValue(forKey: key)
                self.beginControl(key)
            }
        }
        pending[key] = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func beginControl(_ key: String) {
        guard let request = buffers[key]?.takeNext() else { return }
        lastStarted[key] = ProcessInfo.processInfo.systemUptime
        session.perform { [weak self] hardware in
            let success = CGDisplayIsActive(request.id) != 0 &&
                DisplayIdentity.current(request.id) == request.identity && request.operation(hardware)
            let recovery = hardware.pendingRecovery
            if ControlTrace.enabled {
                let values = request.values.merging(ControlTrace.readback(displayID: request.id)) { _, actual in actual }
                ControlTrace.record(event: "applied", control: request.control, displayID: request.id, values: values, success: success)
            }
            // The continuation must also run during native slider mouse tracking.
            RunLoop.main.perform(inModes: [.common, .eventTracking, .default]) {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let recovery { self.pendingRecovery = recovery }
                    self.buffers[key]?.complete()
                    if self.revisions[key] == request.revision {
                        if success { self.status = "\(request.control) aplicado" }
                        else { self.error = "No se pudo aplicar \(request.control.lowercased()). Revisa DDC/CI, el cable y la compatibilidad. El valor mostrado es el solicitado; pulsa Detectar para volver a leer el monitor." }
                    }
                    self.flushControl(key, interval: request.interval)
                }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }

    func sliderEditingChanged(id: UInt32, control: String, isEditing: Bool) {
        guard !demo else { return }
        ControlTrace.record(event: isEditing ? "dragBegin" : "dragEnd", control: control, displayID: id)
    }

    func setBrightness(_ id: UInt32, value: Double) {
        guard !controlsBlocked, value.isFinite, let i = index(id), !displays[i].disconnected, !displays[i].suspended else { return }
        var settings = displays[i].settings
        settings.brightness = min(1, max(0, value))
        if settings != displays[i].settings { presetSelection.clear(for: displays[i].stableID) }
        setBrightness(at: i, settings: settings, includeColor: false)
        if displays[i].builtIn && syncEnabled { syncExternalBrightness(settings.brightness) }
    }

    private func syncExternalBrightness(_ value: Double) {
        for display in displays where !display.builtIn && !display.suspended && topology.kind(display.id) == .external {
            setBrightness(display.id, value: value)
        }
    }

    // Evaluate the complete image once so a profile's brightness and color share
    // the same dark-preview snapshot, including on software-brightness displays.
    private func setBrightness(at index: Int, settings: DisplaySettings, includeColor: Bool) {
        let previous = displays[index].settings
        displays[index].settings = settings
        let display = displays[index]
        trackDarkAdjustment(id: display.id, previous: previous)
        if display.backend != .software {
            schedule(id: display.id, control: "Brillo") {
                $0.setBrightness(display.id, backend: display.backend, value: settings.brightness)
            }
        }
        if includeColor || display.backend == .software { applyColor(display) }
        if display.builtIn && syncEnabled { lastSourceBrightness = settings.brightness }
    }

    func setColor(_ id: UInt32, change: (inout DisplaySettings) -> Void) {
        guard !controlsBlocked, let i = index(id), !displays[i].disconnected, !displays[i].suspended else { return }
        let previous = displays[i].settings
        change(&displays[i].settings)
        displays[i].settings = displays[i].settings.normalized()
        if previous != displays[i].settings { presetSelection.clear(for: displays[i].stableID) }
        trackDarkAdjustment(id: id, previous: previous)
        applyColor(displays[i])
    }

    private func applyColor(_ display: DisplayItem) {
        guard display.gammaSupported else { return }
        var settings = display.settings
        if display.backend == .software { settings.softwareDimming *= settings.brightness }
        let prepared = settings
        schedule(id: display.id, control: "Color y atenuación") { $0.setColor(display.id, settings: prepared) }
    }

    func setVCP(_ id: UInt32, code: UInt8, value: Double) {
        guard !controlsBlocked, value.isFinite, let i = index(id), !displays[i].disconnected, !displays[i].suspended else { return }
        let maxValue = code == 0x12 ? displays[i].contrastMax : displays[i].volumeMax
        let normalized = min(1, max(0, value))
        if code == 0x12 { displays[i].contrast = normalized } else { displays[i].volume = normalized }
        let raw = UInt16((normalized * Double(maxValue)).rounded())
        schedule(id: id, control: code == 0x12 ? "Contraste" : "Volumen") { $0.setVCP(id, code: code, value: raw) }
    }

    func switchInput(_ id: UInt32, identity: String, input: UInt16) {
        guard !controlsBlocked, let i = index(id), !displays[i].disconnected, displays[i].stableID == identity, !displays[i].suspended else { return }
        displays[i].input = input
        schedule(id: id, control: "Entrada de vídeo") { $0.setVCP(id, code: 0x60, value: input) }
    }

    func suspend(_ id: UInt32, identity: String) {
        guard !controlsBlocked, !loading, let i = index(id), !displays[i].builtIn,
              topology.kind(id) == .external, displays[i].powerSupported,
              displays[i].stableID == identity,
              !displays[i].blackedOut, !displays[i].suspended, visibleCount > 1,
              demo || CGDisplayIsActive(id) != 0 else { return }
        if demo { displays[i].suspended = true; status = "Vista previa de suspensión"; return }
        // Reserve before enqueueing so rapid actions cannot hide the last screen.
        displays[i].suspended = true
        session.perform { [weak self] hardware in
            guard let self else { return }
            let success = DisplayIdentity.current(id) == identity && hardware.setVCP(id, code: 0xD6, value: 4)
            DispatchQueue.main.async {
                if success { self.status = "Suspensión enviada · puede requerir el botón físico para encender" }
                else {
                    self.error = "No se pudo confirmar la suspensión. Comprueba el monitor y vuelve a detectar."
                    self.refresh()
                }
            }
        }
    }

    func setScreenEnabled(id: UInt32, identity: String, enabled: Bool) {
        guard !controlsBlocked, let i = index(id), !displays[i].disconnected, displays[i].stableID == identity else { return }
        if enabled {
            guard !displays[i].suspended else { error = "Este monitor está suspendido por DDC. Enciéndelo con su botón físico y vuelve a detectar."; return }
            if !demo { blackout.restore(id) }
            displays[i].blackedOut = false
            displays[i].blackoutHasTimeout = false
            status = "Pantalla reactivada"
            return
        }
        guard !displays[i].suspended, !displays[i].blackedOut, topology.kind(id) != .placeholder else { return }
        guard demo || DisplayIdentity.current(id) == identity else { error = "La pantalla cambió o ya no está conectada. Vuelve a detectar."; return }
        let remaining = max(0, visibleCount - 1)
        let timeout = ScreenPowerPolicy.recoveryTimeout(remainingVisibleDisplays: remaining)
        // Last-screen blackout is allowed only with timed, click and keyboard recovery.
        if !demo && !blackout.show(id, identity: identity, recoveryTimeout: timeout) {
            error = "No se pudo localizar la pantalla."; return
        }
        displays[i].blackedOut = true
        displays[i].blackoutHasTimeout = timeout != nil
        status = demo ? "Vista previa de pantalla apagada (modo negro)" :
            (timeout != nil ? "Modo negro · se reactivará en 60 s · clic o Escape para volver" : "Modo negro · reactiva el switch, haz clic o pulsa Escape")
    }

    func toggleBlackout(_ id: UInt32) {
        guard let display = displays.first(where: { $0.id == id }) else { return }
        setScreenEnabled(id: id, identity: display.stableID, enabled: display.blackedOut)
    }

    func activePreset(for display: DisplayItem) -> UUID? {
        presetSelection.activePreset(for: display.stableID)
    }

    func canApplyPreset(to display: DisplayItem) -> Bool {
        guard !loading, !controlsBlocked, let current = selected, current.id == display.id,
              current.stableID == display.stableID, !current.disconnected, !current.suspended,
              !(2...5).contains(current.powerState ?? 1) else { return false }
        return demo || UUID(uuidString: current.stableID) != nil
    }

    func applyPreset(_ preset: DisplayPreset) {
        guard let id = selectedID, let i = index(id), canApplyPreset(to: displays[i]) else { return }
        presetSelection.apply(preset.id, to: displays[i].stableID, current: displays[i].settings)
        var safe = preset.settings.normalized()
        safe.softwareDimming = max(0.1, safe.softwareDimming)
        safe.red = max(0.1, safe.red); safe.green = max(0.1, safe.green); safe.blue = max(0.1, safe.blue)
        setBrightness(at: i, settings: safe, includeColor: true)
    }

    func clearPreset() {
        guard let id = selectedID, let i = index(id), canApplyPreset(to: displays[i]),
              let original = presetSelection.removePreset(from: displays[i].stableID) else { return }
        setBrightness(at: i, settings: original, includeColor: true)
    }

    func savePreset(name: String) {
        guard let display = selected else { return }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        presets.append(DisplayPreset(name: String(clean.prefix(40)), settings: display.settings))
        saveCustomPresets()
        status = "Perfil guardado"
    }

    func deletePreset(_ preset: DisplayPreset) {
        guard !BuiltInPresets.all.contains(where: { $0.id == preset.id }) else { return }
        presetSelection.deletePreset(preset.id)
        presets.removeAll { $0.id == preset.id }
        saveCustomPresets()
    }

    private func saveCustomPresets() {
        let custom = presets.filter { preset in !BuiltInPresets.all.contains { $0.id == preset.id } }
        if let data = try? JSONEncoder().encode(custom) { defaults.set(data, forKey: "customPresets") }
    }

    func restore(_ id: UInt32? = nil, ensureVisible: Bool = false) {
        guard !shuttingDown else { return }
        if pendingRecovery != nil { recoverPreviousSession(); return }
        if displaysSleepEnabled || displaySleep.isKeepingMacAwake { setDisplaysSleepEnabled(false) }
        if id == nil || id == connectionRecord?.displayID || connectionRecord == nil { resetExternalDisplayRecovery() }
        guard !restoring else { if ensureVisible { emergencyRecoveryPending = true }; return }
        if let id {
            if let i = index(id) { presetSelection.clear(for: displays[i].stableID) }
        } else {
            presetSelection.clearAll()
        }
        cancelDarkAdjustments(id)
        for item in pending.values { item.invalidate() }
        pending.removeAll(); revisions.removeAll()
        for key in Array(buffers.keys) { buffers[key]?.cancelPending() }
        syncEnabled = false; lastSourceBrightness = nil
        if let id { blackout.restore(id) } else { blackout.restoreAll() }
        restoring = true
        let restoreSettings: (Bool) -> Void = { success in
            self.restoreSettings(id, ensureVisible: ensureVisible, connectionRestored: success)
        }
        if id == nil || id == connectionRecord?.displayID || disconnectRequest != nil {
            reconnectIfNeeded(ensureVisible ? .emergency : .restore, completion: restoreSettings)
        } else {
            restoreSettings(true)
        }
    }

    private func restoreSettings(_ id: UInt32?, ensureVisible: Bool, connectionRestored: Bool) {
        if demo {
            restoring = false
            let target = id
            displays = displays.map { item in
                guard target == nil || target == item.id else { return item }
                return Self.demoDisplays.first { $0.id == item.id } ?? item
            }
            status = "Valores iniciales restaurados en la vista previa"
            return
        }
        status = "Restaurando valores de esta sesión…"
        let targets = displays.filter { !$0.disconnected }.map { EmergencyDisplayTarget(id: $0.id, identity: $0.stableID, backend: $0.backend) }
        session.perform { [weak self] hardware in
            guard let self else { return }
            let success: Bool
            if ensureVisible {
                success = hardware.emergencyRecover(targets) && connectionRestored
            } else if let id {
                success = connectionRestored && hardware.restore(id)
            } else {
                success = hardware.restoreAll() && connectionRestored
            }
            DispatchQueue.main.async {
                self.restoring = false
                for index in self.displays.indices where id == nil || self.displays[index].id == id {
                    let brightness = self.displays[index].settings.brightness
                    self.displays[index].settings = DisplaySettings()
                    self.displays[index].settings.brightness = brightness
                    if ensureVisible && self.displays[index].backend == .software { self.displays[index].settings.brightness = 1 }
                    self.displays[index].blackedOut = false
                    self.displays[index].blackoutHasTimeout = false
                }
                if !success { self.error = "La restauración no fue completa. Enciende el monitor físicamente y vuelve a intentar." }
                self.status = success ? (ensureVisible ? "Recuperación de emergencia completada" : "Valores anteriores a esta sesión restaurados") : "Restauración incompleta"
                if self.emergencyRecoveryPending {
                    self.emergencyRecoveryPending = false
                    self.restore(ensureVisible: true)
                    return
                }
                self.refresh(clearError: success)
            }
        }
    }

    func recoverPreviousSession() {
        guard !demo, !restoring, !shuttingDown else { return }
        guard pendingRecovery != nil else {
            reconnectIfNeeded(.startup) { self.refresh(clearError: $0) }
            return
        }
        restoring = true
        syncEnabled = false
        presetSelection.clearAll()
        cancelDarkAdjustments()
        blackout.restoreAll()
        reconnectIfNeeded(.restore) { self.recoverPreviousSettings(connectionRestored: $0) }
    }

    private func recoverPreviousSettings(connectionRestored: Bool) {
        session.perform { [weak self] hardware in
            let success = hardware.recoverPending(includeDisruptiveChanges: false) && connectionRestored
            let remaining = hardware.pendingRecovery
            DispatchQueue.main.async {
                guard let self else { return }
                self.restoring = false
                self.pendingRecovery = remaining
                self.status = success ? "Ajustes seguros de la sesión anterior recuperados" : "Recuperación pendiente"
                if !success {
                    self.error = "Quedan ajustes sin recuperar. Comprueba la conexión del monitor. Puedes descartar los valores guardados sin cambiar la entrada ni apagarlo."
                }
                self.refresh(clearError: success)
            }
        }
    }

    func discardPreviousSession() {
        guard !demo, pendingRecovery != nil, !restoring, !shuttingDown else { return }
        restoring = true
        session.perform { [weak self] hardware in
            let success = hardware.discardPendingRecovery()
            let remaining = hardware.pendingRecovery
            DispatchQueue.main.async {
                guard let self else { return }
                self.restoring = false
                self.pendingRecovery = remaining
                if !success { self.error = "No se pudo descartar el registro de recuperación." }
                self.refresh(clearError: success)
            }
        }
    }

    private func trackDarkAdjustment(id: UInt32, previous: DisplaySettings) {
        guard let display = displays.first(where: { $0.id == id }) else { return }
        if DarkAdjustmentSafety.requiresReversion(display.settings) {
            if darkAdjustments[id]?.identity != display.stableID {
                darkAdjustments[id] = DarkRecord(identity: display.stableID, preview: DarkAdjustmentPreview(previous: previous, startedAt: ProcessInfo.processInfo.systemUptime))
            }
        }
        // Keep the protection armed even if a subsequent visible value is
        // requested: only a confirmed recovery may clear a dark preview.
        updateDarkAdjustmentTimer()
    }

    private func updateDarkAdjustmentTimer() {
        darkAdjustmentTimer?.invalidate()
        darkAdjustmentTimer = nil
        darkAdjustmentNames = displays.filter { darkAdjustments[$0.id]?.identity == $0.stableID }.map(\.name)
        safetyRecoveryInProgress = darkAdjustments.values.contains { $0.isReverting }
        guard let deadline = darkAdjustments.values.filter({ !$0.isReverting }).map({ $0.retryAfter ?? $0.preview.deadline }).min() else { return }
        let delay = max(0.01, deadline - ProcessInfo.processInfo.systemUptime)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                let now = ProcessInfo.processInfo.systemUptime
                for id in self.darkAdjustments.keys.sorted() where self.darkAdjustments[id].map({ !$0.isReverting && now >= ($0.retryAfter ?? $0.preview.deadline) }) == true {
                    self.revertDarkAdjustment(id)
                }
                self.updateDarkAdjustmentTimer()
            }
        }
        darkAdjustmentTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func revertDarkAdjustments() {
        for id in darkAdjustments.keys.sorted() { revertDarkAdjustment(id) }
        updateDarkAdjustmentTimer()
    }

    private func revertDarkAdjustment(_ id: UInt32, whenVisible: (() -> Void)? = nil) {
        guard var record = darkAdjustments[id], !record.isReverting else { return }
        guard let i = index(id),
              displays[i].stableID == record.identity,
              demo || DisplayIdentity.current(id) == record.identity else {
            darkAdjustments.removeValue(forKey: id)
            return
        }
        for control in ["Brillo", "Color y atenuación"] {
            let key = "\(id)-\(control)"
            pending.removeValue(forKey: key)?.invalidate()
            buffers[key]?.cancelPending()
            revisions.removeValue(forKey: key)
        }
        // A user may already have asked for a visible setting. Confirm that
        // setting rather than overwriting it with an earlier slider position.
        let target = DarkAdjustmentSafety.requiresReversion(displays[i].settings) ? record.preview.original : displays[i].settings
        if target != displays[i].settings { presetSelection.clear(for: record.identity) }
        displays[i].settings = target
        let display = displays[i]
        if display.builtIn && syncEnabled { lastSourceBrightness = target.brightness }
        if demo {
            darkAdjustments.removeValue(forKey: id)
            status = "Ajuste muy oscuro revertido en la demostración"
            updateDarkAdjustmentTimer()
            whenVisible?()
            return
        }
        record.isReverting = true
        darkAdjustments[id] = record
        updateDarkAdjustmentTimer()
        let identity = record.identity
        session.perform { [weak self] hardware in
            var success = false
            if DisplayIdentity.current(id) == identity {
                let brightnessOK = display.backend == .software || hardware.setBrightness(id, backend: display.backend, value: target.brightness)
                var colorSettings = target
                if display.backend == .software { colorSettings.softwareDimming *= target.brightness }
                let colorOK = !display.gammaSupported || hardware.setColor(id, settings: colorSettings)
                success = brightnessOK && colorOK
                if !success {
                    // A disk error must not prevent the visibility rescue.
                    success = hardware.emergencyRecover([EmergencyDisplayTarget(id: id, identity: identity, backend: display.backend)])
                }
            }
            DispatchQueue.main.async {
                guard let self, var current = self.darkAdjustments[id], current.identity == identity else { return }
                if success {
                    self.darkAdjustments.removeValue(forKey: id)
                    self.status = "Ajuste muy oscuro recuperado"
                } else {
                    current.isReverting = false
                    current.retryAfter = ProcessInfo.processInfo.systemUptime + 2
                    self.darkAdjustments[id] = current
                    self.error = "No se ha confirmado una imagen visible. La recuperación se reintentará; si el monitor está apagado, usa su botón físico."
                }
                self.updateDarkAdjustmentTimer()
                if success {
                    if let whenVisible { whenVisible() }
                    else { self.refresh(clearError: false) }
                }
            }
        }
    }

    private func cancelDarkAdjustments(_ id: UInt32? = nil) {
        if let id { darkAdjustments.removeValue(forKey: id) }
        else { darkAdjustments.removeAll() }
        updateDarkAdjustmentTimer()
    }

    func shutdown(completion: @escaping (Bool) -> Void) {
        shuttingDown = true
        presetSelection.clearAll()
        if !demo && (displaysSleepEnabled || displaySleep.isKeepingMacAwake) { displaySleep.wakeDisplays() }
        displaySleep.stopKeepingMacAwake()
        resetExternalDisplayRecovery()
        displaysSleepEnabled = false
        syncEnabled = false
        cancelDarkAdjustments()
        for item in pending.values { item.invalidate() }
        pending.removeAll()
        for key in Array(buffers.keys) { buffers[key]?.cancelPending() }
        revisions.removeAll()
        blackout.restoreAll()
        reconnectIfNeeded(.shutdown) { connectionRestored in
            if self.demo { completion(connectionRestored); return }
            self.session.perform { hardware in
                let success = hardware.restoreAll() && connectionRestored
                DispatchQueue.main.async { completion(success) }
            }
        }
    }

    func cancelShutdown() { shuttingDown = false }

    func adjustSelectedBrightness(_ delta: Double) {
        let target = displays.first { display in
            guard let screen = NSScreen.screens.first(where: { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.id }) else { return false }
            return screen.frame.contains(NSEvent.mouseLocation)
        } ?? selected
        guard let target else { return }
        setBrightness(target.id, value: target.settings.brightness + delta)
    }

    private func pollSync() {
        guard syncEnabled, !syncInFlight, !loading, !controlsBlocked, !displaysSleepEnabled,
              let source = displays.first(where: { $0.builtIn && !$0.disconnected && $0.backend == .apple }), !demo else { return }
        // A queued write or a stale read could echo a local profile change to
        // other monitors. Only synchronize samples taken after the last write.
        let key = "\(source.id)-Brillo"
        guard buffers[key]?.hasPending != true, buffers[key]?.isInFlight != true else { return }
        let revision = revisions[key]
        syncInFlight = true
        session.perform { [weak self] hardware in
            guard let self else { return }
            let value = hardware.readBrightness(source.id, backend: .apple)
            DispatchQueue.main.async {
                self.syncInFlight = false
                guard self.syncEnabled, !self.controlsBlocked, self.revisions[key] == revision, let i = self.index(source.id),
                      !self.displays[i].disconnected, self.displays[i].stableID == source.stableID, let value else { return }
                guard self.lastSourceBrightness == nil || abs(value - self.lastSourceBrightness!) > 0.015 else { return }
                self.lastSourceBrightness = value
                if abs(self.displays[i].settings.brightness - value) > 0.015 {
                    self.presetSelection.clear(for: source.stableID)
                }
                self.displays[i].settings.brightness = value
                self.syncExternalBrightness(value)
            }
        }
    }

    static var demoDisplays: [DisplayItem] {
        var internalSettings = DisplaySettings(); internalSettings.brightness = 0.72
        var externalSettings = DisplaySettings(); externalSettings.brightness = 0.65
        return [
            DisplayItem(id: 1, stableID: DisplayConnectionController.demoBuiltInIdentity.uuidString, name: "Pantalla del MacBook", builtIn: true, isMain: true, resolution: "3024 × 1964", backend: .apple, gammaSupported: true, settings: internalSettings),
            DisplayItem(id: 2, stableID: DisplayConnectionController.demoExternalIdentity.uuidString, name: "Monitor de escritorio", builtIn: false, isMain: false, resolution: "3840 × 2160", backend: .ddc, gammaSupported: true, settings: externalSettings, contrast: 0.7, volume: 0.35, input: 0x0F, powerSupported: true)
        ]
    }
}

private struct ConnectionState: Sendable {
    let available: Bool
    let record: BuiltInDisconnectRecord?
    let markerReadError: String?
    let error: String?

    init(_ controller: DisplayConnectionController) {
        available = controller.isAvailable
        record = controller.record
        markerReadError = controller.markerReadError
        error = controller.errorMessage
    }
}

extension DisplayStore {
    private typealias Target = (id: UInt32, builtIn: Bool)

    private var currentTarget: Target? {
        if let record = connectionRecord { return (record.displayID, record.isBuiltIn) }
        return pendingTarget
    }

    /// The displays that would keep showing an image without `target`. They must
    /// still be the displays for which we know the blackout and DDC state.
    private func remainingDisplays(for target: Target) -> [(id: UInt32, state: BuiltInDisconnectPolicy.External)] {
        let online: Set<UInt32>
        if target.builtIn { online = Set(onlineExternalDisplayIDs()) }
        else {
            online = Set((topology.onlineDisplayIDs() ?? drawableDisplays().map(\.id))
                .filter { topology.kind($0) != .placeholder })
        }
        return displays.filter {
            $0.id != target.id && !$0.disconnected && (!target.builtIn || !$0.builtIn) && online.contains($0.id)
        }.map { display in
            let samePanel = demo || topology.identity(display.id)?.uuidString == display.stableID
            let active = topology.isActive(display.id)
            let ddcAsleep = display.powerState.map { (2...5).contains($0) } ?? false
            return (display.id, .init(online: samePanel, active: active,
                                      blackedOut: display.blackedOut, suspended: display.suspended || ddcAsleep))
        }
    }

    private func visibleRemainingIDs(for target: Target) -> Set<UInt32> {
        Set(remainingDisplays(for: target).compactMap { $0.state.isVisible ? $0.id : nil })
    }

    /// The screens that can show the trial notice: those left for the display
    /// that is disconnected, or for the built-in panel before any disconnection.
    var visibleDisconnectExternalIDs: Set<UInt32> {
        if let target = currentTarget { return visibleRemainingIDs(for: target) }
        guard let panel = displays.first(where: \.builtIn) else { return [] }
        return visibleRemainingIDs(for: (panel.id, true))
    }

    var disconnectedDisplay: DisplayItem? { displays.first(where: \.disconnected) }
    var disconnectedIsBuiltIn: Bool { currentTarget?.builtIn ?? true }
    var disconnectedTitle: String {
        guard let record = connectionRecord, !record.isBuiltIn else { return "Pantalla integrada desconectada" }
        return "\(disconnectedSnapshot?.name ?? "Monitor externo") desconectado"
    }

    func disconnectBlockedReason(for display: DisplayItem) -> String? {
        if shuttingDown { return "La app está restaurando las pantallas para salir." }
        if reconnecting || disconnectRequest != nil { return "Se está cambiando la conexión de una pantalla." }
        if let record = connectionRecord {
            let same = record.displayID == display.id || record.identity.uuidString == display.stableID
            return same ? nil : "Ya hay otra pantalla desconectada. Reconéctala primero."
        }
        if let markerReadError { return "No se puede leer la marca de desconexión. \(markerReadError)" }
        if !display.builtIn && !allowExternalDisconnect {
            return "Desactivado: en la prueba real el monitor no volvió a encenderse."
        }
        let asleep = displaysSleepEnabled || (!demo && displaySleep.displaysAreAsleep)
        let remaining = remainingDisplays(for: (display.id, display.builtIn)).map(\.state)
        let reason = display.builtIn
            ? BuiltInDisconnectPolicy.blockedReason(isBuiltIn: true, isAvailable: connectionAvailable,
                externals: remaining, displaysAsleep: asleep, controlsBlocked: controlsBlocked || loading,
                recoveryPending: pendingRecovery != nil, shuttingDown: shuttingDown)
            : BuiltInDisconnectPolicy.externalBlockedReason(isExternal: topology.kind(display.id) == .external,
                isAvailable: connectionAvailable, remaining: remaining, displaysAsleep: asleep,
                controlsBlocked: controlsBlocked || loading, recoveryPending: pendingRecovery != nil,
                shuttingDown: shuttingDown)
        if let reason { return reason }
        guard UUID(uuidString: display.stableID) != nil else { return "Falta la identidad de la pantalla." }
        return nil
    }

    var builtInDisconnectBlockedReason: String? {
        if let panel = displays.first(where: \.builtIn) { return disconnectBlockedReason(for: panel) }
        if shuttingDown { return "La app está restaurando las pantallas para salir." }
        if connectionRecord != nil { return "Ya hay otra pantalla desconectada. Reconéctala primero." }
        return BuiltInDisconnectPolicy.blockedReason(isBuiltIn: false, isAvailable: connectionAvailable,
            externals: [], displaysAsleep: false, controlsBlocked: false, recoveryPending: false, shuttingDown: false)
    }

    /// The external monitor that the shortcut and the quick switch act upon.
    var externalDisconnectTarget: DisplayItem? {
        if let disconnected = disconnectedDisplay, !disconnected.builtIn { return disconnected }
        let externals = displays.filter { !$0.builtIn && !$0.disconnected && topology.kind($0.id) == .external }
        return externals.first { $0.id == selectedID } ?? externals.first
    }

    func toggleBuiltInDisconnect() { setBuiltInDisconnected(connectionRecord == nil) }

    func toggleExternalDisconnect() {
        if connectionRecord != nil { setBuiltInDisconnected(false); return }
        guard allowExternalDisconnect else { return }
        guard let target = externalDisconnectTarget else { error = "No hay ningún monitor externo conectado."; return }
        setDisplayDisconnected(target, true)
    }

    /// `false` reconnects whichever display is disconnected.
    func setBuiltInDisconnected(_ disconnected: Bool) {
        if !disconnected {
            reconnectIfNeeded(.restore) { self.refresh(clearError: $0) }
            return
        }
        guard let panel = displays.first(where: \.builtIn) else { error = builtInDisconnectBlockedReason; return }
        setDisplayDisconnected(panel, true)
    }

    func setDisplayDisconnected(_ display: DisplayItem, _ disconnected: Bool) {
        if !disconnected { setBuiltInDisconnected(false); return }
        if let reason = disconnectBlockedReason(for: display) { error = reason; return }
        guard connectionRecord == nil,
              let panel = displays.first(where: { $0.id == display.id && $0.stableID == display.stableID && !$0.disconnected }),
              let identity = UUID(uuidString: panel.stableID) else { return }
        // Resolve a pending dark preview while writes are still possible. A
        // failed rescue keeps its retry and never proceeds to disconnection.
        if darkAdjustments[panel.id] != nil {
            revertDarkAdjustment(panel.id) { [weak self] in self?.setDisplayDisconnected(panel, true) }
            return
        }
        let target: Target = (panel.id, panel.builtIn)
        let eligible = visibleRemainingIDs(for: target)
        let request = Progress(totalUnitCount: 1)
        disconnectRequest = request
        pendingTarget = target
        let initialExternals = currentExternalIDs()
        externalIDsBeforeConfiguration = initialExternals
        disconnectedSnapshot = panel
        if !demo { blackout.restore(panel.id) }
        if let i = index(panel.id) {
            displays[i].blackedOut = false
            displays[i].blackoutHasTimeout = false
            disconnectedSnapshot = displays[i]
        }
        cancelDarkAdjustments(panel.id)
        for key in buffers.keys.filter({ $0.hasPrefix("\(panel.id)-") }) {
            pending.removeValue(forKey: key)?.invalidate()
            buffers[key]?.cancelPending()
            revisions.removeValue(forKey: key)
        }
        if panel.builtIn { lastSourceBrightness = nil }
        session.performConnection { [weak self] connection, hardware in
            let recovery = hardware.pendingRecovery
            let success = recovery == nil && !request.isCancelled &&
                connection.disconnect(displayID: panel.id, identity: identity, isBuiltIn: panel.builtIn,
                                      eligibleExternalIDs: eligible, stillRequested: { !request.isCancelled })
            let state = ConnectionState(connection)
            DispatchQueue.main.async {
                guard let self else { return }
                self.disconnectRequest = nil
                self.pendingTarget = nil
                if let recovery { self.pendingRecovery = recovery }
                self.applyConnectionState(state, success: success)
                if success && !self.reconnecting {
                    self.trial.begin()
                    self.disconnectTrialSeconds = self.trial.secondsRemaining
                    self.inputWake.reset()
                    // With the marker stored, the disabled external stays in the set.
                    self.externalDisconnectArm(initialExternals)
                    self.status = panel.builtIn ? "Pantalla integrada desconectada" : "\(panel.name) desconectado"
                    self.reconnectIfNeeded(.topologyChange)
                }
            }
        }
    }

    private func externalDisconnectArm(_ initialExternals: Set<String>) {
        externalDisplayRecovery.arm(connectedExternalIDs: initialExternals)
        _ = externalDisplayRecovery.observe(connectedExternalIDs: currentExternalIDs())
        recoveryCycles = 0
        recoveryExpiry?.invalidate()
    }

    func confirmBuiltInDisconnect() {
        guard !reconnecting, !shuttingDown else { return }
        trial.confirm()
        disconnectTrialSeconds = trial.secondsRemaining
    }

    /// Drops an external monitor that can no longer be enabled, without touching displays.
    func forgetDisconnectedExternal() {
        guard connectionRecord?.isBuiltIn == false, !reconnecting, !shuttingDown else { return }
        session.performConnection { [weak self] connection, _ in
            let success = connection.forgetExternal()
            let state = ConnectionState(connection)
            DispatchQueue.main.async {
                guard let self else { return }
                self.applyConnectionState(state, success: success)
                if success { self.status = "Monitor olvidado · vuelve a enchufarlo si sigue apagado" }
                self.refresh(clearError: success)
            }
        }
    }

    /// Whether a real display other than the disconnected one is still present.
    private func hasRemainingDisplay(_ externalIDs: Set<String>?) -> Bool {
        if let target = currentTarget, !target.builtIn {
            let online = topology.onlineDisplayIDs() ?? drawableDisplays().map(\.id)
            return online.contains { $0 != target.id && topology.kind($0) != .placeholder }
        }
        return !(externalIDs?.isEmpty ?? onlineExternalDisplayIDs().isEmpty)
    }

    private func reconnectIfNeeded(_ event: BuiltInDisconnectPolicy.Event, externalIDs: Set<String>? = nil,
                                   completion: ((Bool) -> Void)? = nil) {
        let possibleMarker = connectionRecord != nil || disconnectRequest != nil || checkingRecovery || markerReadError != nil
        guard possibleMarker, BuiltInDisconnectPolicy.requiresReconnect(event, hasMarker: true,
            hasOnlineExternal: (event == .wake || event == .topologyChange) && hasRemainingDisplay(externalIDs)) else {
            completion?(true)
            return
        }
        disconnectRequest?.cancel()
        if let completion { reconnectCompletions.append(completion) }
        guard !reconnecting else { return }
        reconnecting = true
        let wasBuiltIn = disconnectedIsBuiltIn
        externalIDsBeforeConfiguration = externalIDs ?? currentExternalIDs()
        session.performConnection { [weak self] connection, _ in
            let success = connection.reconnect()
            let state = ConnectionState(connection)
            DispatchQueue.main.async {
                guard let self else { return }
                self.reconnecting = false
                self.applyConnectionState(state, success: success)
                if success {
                    self.status = wasBuiltIn ? "Pantalla integrada reconectada" : "Monitor externo reconectado"
                    if !self.displaysSleepEnabled {
                        if event == .topologyChange || event == .wake {
                            self.expireExternalRecoveryAfterWake()
                        } else { self.resetExternalDisplayRecovery() }
                    }
                }
                let callbacks = self.reconnectCompletions
                self.reconnectCompletions.removeAll()
                callbacks.forEach { $0(success) }
            }
        }
    }

    private func applyConnectionState(_ state: ConnectionState, success: Bool) {
        connectionAvailable = state.available
        connectionRecord = state.record
        markerReadError = state.markerReadError
        if let message = state.markerReadError ?? (success ? nil : state.error) { error = message }
        if state.record != nil || state.markerReadError != nil {
            includeDisconnectedDisplay()
            if !success {
                // A dying guard can briefly hold the directory lock during startup.
                // Retry a secure read, with backoff for persistently unreadable files.
                let delay = state.record == nil ? markerRetryDelay : 2
                reconnectRetryAt = connectionNow() + delay
                markerRetryDelay = min(60, delay * 2)
                if state.record?.isBuiltIn == false { externalReconnectFailed = true }
            }
            if connectionTimer == nil {
                nextExternalCheck = connectionNow() + 2
                let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.tickConnection() }
                }
                connectionTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            }
        } else {
            connectionTimer?.invalidate()
            connectionTimer = nil
            trial.end()
            disconnectTrialSeconds = nil
            reconnectRetryAt = nil
            markerRetryDelay = 2
            externalReconnectFailed = false
            inputWake.reset()
            if let i = displays.firstIndex(where: { $0.disconnected }) {
                if let disconnectedSnapshot { displays[i] = disconnectedSnapshot }
                else {
                    // After startup recovery there may be no probe yet. Keep the
                    // UUID available to an emergency restore queued behind enable.
                    displays[i].name = displays[i].builtIn ? "Pantalla integrada" : "Monitor externo"
                    displays[i].disconnected = false
                }
            }
            disconnectedSnapshot = nil
        }
    }

    private func includeDisconnectedDisplay() {
        guard let record = connectionRecord else { return }
        var panel = disconnectedSnapshot ?? DisplayItem(id: record.displayID, stableID: record.identity.uuidString,
            name: record.isBuiltIn ? "Pantalla integrada" : "Monitor externo", builtIn: record.isBuiltIn,
            isMain: false, resolution: "", backend: record.isBuiltIn ? .apple : .software,
            gammaSupported: false, settings: DisplaySettings())
        panel.name = record.isBuiltIn ? "Pantalla integrada · desconectada" : "\(panel.name) · desconectado"
        panel.disconnected = true
        displays.removeAll { $0.id == record.displayID || $0.stableID == panel.stableID }
        if record.isBuiltIn { displays.insert(panel, at: 0) } else { displays.append(panel) }
    }

    func tickConnection() {
        guard connectionTimer != nil, !reconnecting, !shuttingDown else { return }
        let seconds = trial.secondsRemaining
        if disconnectTrialSeconds != seconds { disconnectTrialSeconds = seconds }
        if let retry = reconnectRetryAt {
            if connectionNow() >= retry { setBuiltInDisconnected(false) }
            return
        }
        trial.reconnectIfExpired { setBuiltInDisconnected(false) }
        guard !reconnecting else { return }
        let now = connectionNow()
        if let record = connectionRecord, now >= nextExternalCheck {
            nextExternalCheck = now + 2
            if !hasRemainingDisplay(nil) {
                // Treat a missed notification as the same observed removal, including
                // the two-cycle rescue sequence and refresh after reconnection.
                handleDisplayTopologyChange(record.isBuiltIn ? [] : currentExternalIDs())
                return
            }
        }
        if wakeOnInputEnabled, connectionRecord?.isBuiltIn == false, seconds == nil,
           inputWake.observe(idle: inputIdle()) {
            setBuiltInDisconnected(false)
            return
        }
        guard !guardCheckPending else { return }
        guardCheckPending = true
        session.performConnection { [weak self] connection, _ in
            let lostGuard = connection.needsGuardRecovery
            DispatchQueue.main.async {
                guard let self else { return }
                self.guardCheckPending = false
                if lostGuard { self.setBuiltInDisconnected(false) }
            }
        }
    }
}
