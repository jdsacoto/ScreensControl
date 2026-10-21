import AppKit
import Combine
import CoreGraphics
import ScreenCore
import ScreenHardware

struct DisplayItem: Identifiable, Sendable {
    let id: UInt32
    let stableID: String
    let name: String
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
    let demo: Bool
    private let session: HardwareSession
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
    private let displaySleep = DisplaySleepController()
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

    var controlsBlocked: Bool { restoring || checkingRecovery || pendingRecovery != nil || shuttingDown || safetyRecoveryInProgress }

    var selected: DisplayItem? { displays.first { $0.id == selectedID } }
    var visibleCount: Int {
        let connected = Set(NSScreen.screens.compactMap { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value })
        return displays.filter { !$0.blackedOut && !$0.suspended && (demo || connected.contains($0.id)) }.count
    }
    var hasSyncSource: Bool { displays.contains { $0.builtIn && $0.backend == .apple } }
    var externalMonitorSummary: String {
        externalMonitorNames.isEmpty ? "Ningún monitor externo conectado" : externalMonitorNames.joined(separator: "\n")
    }

    init(demo: Bool) {
        self.demo = demo
        session = HardwareSession(persistenceEnabled: !demo)
        checkingRecovery = !demo
        defaults = demo ? UserDefaults(suiteName: "app.screenscontrol.demo")! : .standard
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
            self.recoveryExpiry?.invalidate()
            let timer = Timer(timeInterval: 120, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.resetExternalDisplayRecovery() }
            }
            self.recoveryExpiry = timer
            RunLoop.main.add(timer, forMode: .common)
        }
    }

    func start() {
        guard !started else { return }
        started = true
        if demo { refresh() }
        else {
            session.perform { [weak self] hardware in
                let recovery = hardware.pendingRecovery
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.pendingRecovery = recovery
                    self.checkingRecovery = false
                    self.refresh()
                }
            }
        }
        syncTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.pollSync() }
        }
    }

    func index(_ id: UInt32) -> Int? { displays.firstIndex { $0.id == id } }

    func enableBrightnessRecovery() { onEnableBrightnessRecovery?() }
    func openBrightnessRecoverySettings() { BrightnessRecoveryKeyMonitor.openInputMonitoringSettings() }

    func emergencyRecoverDisplays() {
        // Wake unconditionally: the first press may already have awakened macOS,
        // even though a stuck overlay or zero-brightness panel still needs rescue.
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
            resetExternalDisplayRecovery()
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
                self.resetExternalDisplayRecovery()
                self.error = "No se pudieron apagar las pantallas: \(failure.localizedDescription)"
                self.status = "Modo de pantallas apagadas no activado"
            }
        }
    }

    private func currentExternalIDs() -> Set<String> {
        if demo { return Set(displays.filter { !$0.builtIn }.map(\.stableID)) }
        return Set(onlineExternalDisplayIDs().map { DisplayIdentity.current($0) ?? "external-\($0)" })
    }

    private func onlineExternalDisplayIDs() -> [UInt32] {
        // NSScreen only describes drawable screens and may omit a mirror target.
        // Online displays also include mirrored and sleeping physical outputs.
        var ids = [CGDirectDisplayID](repeating: 0, count: 64)
        var count: UInt32 = 0
        if CGGetOnlineDisplayList(UInt32(ids.count), &ids, &count) == .success {
            return ids.prefix(min(Int(count), ids.count)).filter { CGDisplayIsBuiltin($0) == 0 }
        }
        return NSScreen.screens.compactMap { screen in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value,
                  CGDisplayIsBuiltin(id) == 0 else { return nil }
            return id
        }
    }

    private func updateExternalMonitorNames() {
        if demo {
            externalMonitorNames = displays.filter { !$0.builtIn }.map(\.name)
            return
        }
        var reportedNames: [UInt32: String] = [:]
        for screen in NSScreen.screens {
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { continue }
            reportedNames[id] = Self.displayName(screen.localizedName, builtIn: CGDisplayIsBuiltin(id) != 0)
        }
        externalMonitorNames = onlineExternalDisplayIDs().map { id in
            if let name = reportedNames[id] { return name }
            // Reuse a known model name only if the same physical panel remains.
            let identity = DisplayIdentity.current(id)
            return displays.first { $0.id == id && $0.stableID == identity }?.name ?? "Monitor externo"
        }
    }

    private static func displayName(_ reportedName: String, builtIn: Bool) -> String {
        let name = reportedName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? (builtIn ? "Pantalla del MacBook" : "Monitor externo") : name
    }

    private func resetExternalDisplayRecovery() {
        recoveryExpiry?.invalidate()
        recoveryExpiry = nil
        externalDisplayRecovery.reset()
        recoveryCycles = 0
    }

    func handleDisplayTopologyChange() {
        updateExternalMonitorNames()
        blackout.restoreAll()
        if externalDisplayRecovery.observe(connectedExternalIDs: currentExternalIDs()) {
            emergencyRecoverDisplays()
            status = "Dos ciclos de monitor externo detectados · restauración de emergencia"
            return
        }
        recoveryCycles = externalDisplayRecovery.completedCycles
        if !displaysSleepEnabled { refresh() }
    }

    func refresh(clearError: Bool = true) {
        updateExternalMonitorNames()
        guard !loading else {
            refreshPending = true
            refreshPendingClearsError = refreshPendingClearsError && clearError
            return
        }
        if demo {
            if displays.isEmpty { displays = Self.demoDisplays; selectedID = displays.first?.id }
            updateExternalMonitorNames()
            status = "Demostración activa · los controles no modifican hardware"
            return
        }
        loading = true
        if clearError { error = nil }
        let generation = UUID()
        refreshGeneration = generation
        let snapshots = NSScreen.screens.compactMap { screen -> (UInt32, String, String, Bool, Bool, String)? in
            guard let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value else { return nil }
            let uuid = DisplayIdentity.current(id) ?? "display-\(id)"
            let builtIn = CGDisplayIsBuiltin(id) != 0
            return (id, uuid, Self.displayName(screen.localizedName, builtIn: builtIn), builtIn, CGDisplayIsMain(id) != 0,
                    "\(CGDisplayPixelsWide(id)) × \(CGDisplayPixelsHigh(id))")
        }
        session.perform { [weak self] hardware in
            guard let self else { return }
            let items = snapshots.map { id, uuid, name, builtIn, isMain, resolution -> DisplayItem in
                let probe = hardware.probe(id, builtIn: builtIn)
                var settings = DisplaySettings()
                settings.brightness = probe.brightness
                return DisplayItem(id: id, stableID: uuid, name: name, builtIn: builtIn, isMain: isMain,
                    resolution: resolution, backend: probe.backend, gammaSupported: probe.gamma, settings: settings,
                    contrast: probe.contrast.flatMap { $0.maximum > 0 ? Double($0.current) / Double($0.maximum) : nil },
                    contrastMax: probe.contrast?.maximum ?? 100,
                    volume: probe.volume.flatMap { $0.maximum > 0 ? Double($0.current) / Double($0.maximum) : nil },
                    volumeMax: probe.volume?.maximum ?? 100,
                    input: probe.input?.current, powerSupported: probe.power != nil, powerState: probe.power?.current)
            }
            DispatchQueue.main.async {
                guard self.refreshGeneration == generation else { return }
                let previous = self.displays
                self.displays = items.map { item in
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
                if !items.contains(where: { $0.id == self.selectedID }) { self.selectedID = items.first?.id }
                self.loading = false
                self.status = items.isEmpty ? "No hay pantallas accesibles en esta sesión de macOS" : "\(items.count) pantalla\(items.count == 1 ? "" : "s") detectada\(items.count == 1 ? "" : "s")"
                if !self.hasSyncSource { self.syncEnabled = false }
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
        guard let display = displays.first(where: { $0.id == id }) else { return }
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
        guard !controlsBlocked, value.isFinite, let i = index(id), !displays[i].suspended else { return }
        let previous = displays[i].settings
        displays[i].settings.brightness = min(1, max(0, value))
        trackDarkAdjustment(id: id, previous: previous)
        let display = displays[i]
        if display.backend == .software {
            applyColor(display)
        } else {
            schedule(id: id, control: "Brillo") { $0.setBrightness(id, backend: display.backend, value: display.settings.brightness) }
        }
        if display.builtIn && syncEnabled {
            lastSourceBrightness = value
            for other in displays where !other.builtIn && !other.suspended { setBrightness(other.id, value: value) }
        }
    }

    func setColor(_ id: UInt32, change: (inout DisplaySettings) -> Void) {
        guard !controlsBlocked, let i = index(id), !displays[i].suspended else { return }
        let previous = displays[i].settings
        change(&displays[i].settings)
        displays[i].settings = displays[i].settings.normalized()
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
        guard !controlsBlocked, value.isFinite, let i = index(id), !displays[i].suspended else { return }
        let maxValue = code == 0x12 ? displays[i].contrastMax : displays[i].volumeMax
        let normalized = min(1, max(0, value))
        if code == 0x12 { displays[i].contrast = normalized } else { displays[i].volume = normalized }
        let raw = UInt16((normalized * Double(maxValue)).rounded())
        schedule(id: id, control: code == 0x12 ? "Contraste" : "Volumen") { $0.setVCP(id, code: code, value: raw) }
    }

    func switchInput(_ id: UInt32, identity: String, input: UInt16) {
        guard !controlsBlocked, let i = index(id), displays[i].stableID == identity, !displays[i].suspended else { return }
        displays[i].input = input
        schedule(id: id, control: "Entrada de vídeo") { $0.setVCP(id, code: 0x60, value: input) }
    }

    func suspend(_ id: UInt32, identity: String) {
        guard !controlsBlocked, let i = index(id), !displays[i].builtIn, displays[i].powerSupported,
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
        guard !controlsBlocked, let i = index(id), displays[i].stableID == identity else { return }
        if enabled {
            guard !displays[i].suspended else { error = "Este monitor está suspendido por DDC. Enciéndelo con su botón físico y vuelve a detectar."; return }
            if !demo { blackout.restore(id) }
            displays[i].blackedOut = false
            displays[i].blackoutHasTimeout = false
            status = "Pantalla reactivada"
            return
        }
        guard !displays[i].suspended, !displays[i].blackedOut else { return }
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

    func applyPreset(_ preset: DisplayPreset) {
        guard !controlsBlocked, let id = selectedID, let i = index(id), !displays[i].suspended else { return }
        let previous = displays[i].settings
        var safe = preset.settings.normalized()
        safe.softwareDimming = max(0.1, safe.softwareDimming)
        safe.red = max(0.1, safe.red); safe.green = max(0.1, safe.green); safe.blue = max(0.1, safe.blue)
        displays[i].settings = safe
        trackDarkAdjustment(id: id, previous: previous)
        setBrightness(id, value: safe.brightness)
        if let updated = index(id) { applyColor(displays[updated]) }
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
        resetExternalDisplayRecovery()
        guard !restoring else { if ensureVisible { emergencyRecoveryPending = true }; return }
        cancelDarkAdjustments(id)
        for item in pending.values { item.invalidate() }
        pending.removeAll(); revisions.removeAll()
        for key in Array(buffers.keys) { buffers[key]?.cancelPending() }
        syncEnabled = false; lastSourceBrightness = nil
        if let id { blackout.restore(id) } else { blackout.restoreAll() }
        if demo {
            let target = id
            displays = displays.map { item in
                guard target == nil || target == item.id else { return item }
                return Self.demoDisplays.first { $0.id == item.id } ?? item
            }
            status = "Valores iniciales restaurados en la vista previa"
            return
        }
        restoring = true
        status = "Restaurando valores de esta sesión…"
        let targets = displays.map { EmergencyDisplayTarget(id: $0.id, identity: $0.stableID, backend: $0.backend) }
        session.perform { [weak self] hardware in
            guard let self else { return }
            let success = ensureVisible ? hardware.emergencyRecover(targets) : (id.map { hardware.restore($0) } ?? hardware.restoreAll())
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
        guard !demo, pendingRecovery != nil, !restoring, !shuttingDown else { return }
        restoring = true
        syncEnabled = false
        cancelDarkAdjustments()
        blackout.restoreAll()
        session.perform { [weak self] hardware in
            let success = hardware.recoverPending(includeDisruptiveChanges: false)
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

    private func revertDarkAdjustment(_ id: UInt32) {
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
        displays[i].settings = target
        let display = displays[i]
        if demo {
            darkAdjustments.removeValue(forKey: id)
            status = "Ajuste muy oscuro revertido en la demostración"
            return
        }
        record.isReverting = true
        darkAdjustments[id] = record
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
                    self.refresh(clearError: false)
                } else {
                    current.isReverting = false
                    current.retryAfter = ProcessInfo.processInfo.systemUptime + 2
                    self.darkAdjustments[id] = current
                    self.error = "No se ha confirmado una imagen visible. La recuperación se reintentará; si el monitor está apagado, usa su botón físico."
                }
                self.updateDarkAdjustmentTimer()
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
        if displaysSleepEnabled || displaySleep.isKeepingMacAwake { displaySleep.wakeDisplays() }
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
        if demo { DispatchQueue.main.async { completion(true) }; return }
        session.perform { hardware in
            let success = hardware.restoreAll()
            DispatchQueue.main.async { completion(success) }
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
              let source = displays.first(where: { $0.builtIn && $0.backend == .apple }), !demo else { return }
        syncInFlight = true
        session.perform { [weak self] hardware in
            guard let self else { return }
            let value = hardware.readBrightness(source.id, backend: .apple)
            DispatchQueue.main.async {
                self.syncInFlight = false
                guard self.syncEnabled, let value else { return }
                guard self.lastSourceBrightness == nil || abs(value - self.lastSourceBrightness!) > 0.015 else { return }
                self.lastSourceBrightness = value
                if let i = self.index(source.id) { self.displays[i].settings.brightness = value }
                for display in self.displays where !display.builtIn && !display.suspended { self.setBrightness(display.id, value: value) }
            }
        }
    }

    static var demoDisplays: [DisplayItem] {
        var internalSettings = DisplaySettings(); internalSettings.brightness = 0.72
        var externalSettings = DisplaySettings(); externalSettings.brightness = 0.65
        return [
            DisplayItem(id: 1, stableID: "demo-internal", name: "Pantalla del MacBook", builtIn: true, isMain: true, resolution: "3024 × 1964", backend: .apple, gammaSupported: true, settings: internalSettings),
            DisplayItem(id: 2, stableID: "demo-external", name: "Monitor de escritorio", builtIn: false, isMain: false, resolution: "3840 × 2160", backend: .ddc, gammaSupported: true, settings: externalSettings, contrast: 0.7, volume: 0.35, input: 0x0F, powerSupported: true)
        ]
    }
}
