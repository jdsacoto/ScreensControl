import SwiftUI
import AppKit
import ScreenCore

/// Shares the running app's store; opening the menu never starts a new session.
struct QuickControlsView: View {
    @EnvironmentObject var store: DisplayStore
    @EnvironmentObject var loginItem: LoginItemController
    @EnvironmentObject var lidAwake: LidAwakeController
    @StateObject private var ui = QuickControlsState()
    @AppStorage("quickControlsTab") private var tab = QuickTab.image
    let openApp: () -> Void
    let quitApp: () -> Void

    private let amber = Color(red: 1, green: 0.64, blue: 0.30)
    private let secondary = Color.white.opacity(0.55)
    private let background = Color(red: 0.065, green: 0.075, blue: 0.09)

    var body: some View {
        VStack(spacing: 0) {
            header
            SafetyNoticesView().padding(.horizontal, 18)
            tabBar
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if store.demo {
                        Label("Demostración · sin cambios en tus pantallas", systemImage: "play.rectangle")
                            .font(.system(size: 10)).foregroundStyle(amber)
                    }
                    switch tab {
                    case .image: imageTab
                    case .power: powerTab
                    case .more: moreTab
                    }
                    if let error = store.error {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle")
                            Text(error).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Button { store.error = nil } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).accessibilityLabel("Ocultar error")
                        }.font(.system(size: 10)).foregroundStyle(amber)
                    }
                }
                .padding(18)
            }
            footer
        }
        .frame(width: 380, height: 640)
        .background(background)
        .preferredColorScheme(.dark)
        .tint(amber)
        .alert("Suspender monitor por DDC", isPresented: Binding(
            get: { ui.pendingPower != nil },
            set: { if !$0 { ui.pendingPower = nil } }
        )) {
            Button("Cancelar", role: .cancel) { ui.pendingPower = nil }
            Button("Suspender monitor", role: .destructive) {
                if let target = ui.pendingPower {
                    store.suspend(target.id, identity: target.identity)
                }
                ui.pendingPower = nil
            }
        } message: {
            Text("El monitor puede dejar de aceptar comandos DDC. Para encenderlo de nuevo quizá debas usar su botón físico. Se conservará otra pantalla visible.")
        }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(QuickTab.allCases, id: \.self) { item in
                Button { tab = item } label: {
                    VStack(spacing: 4) {
                        Image(systemName: item.symbol).font(.system(size: 14))
                        Text(item.title).font(.system(size: 10, weight: .medium))
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .foregroundStyle(tab == item ? amber : secondary)
                    .background(tab == item ? amber.opacity(0.1) : Color.white.opacity(0.03),
                                in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(RoundedRectangle(cornerRadius: 9))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityAddTraits(tab == item ? .isSelected : [])
                .help(item.help)
            }
        }
        .padding(.horizontal, 18).padding(.top, 10).padding(.bottom, 2)
    }

    /// Brightness, color and profiles of one screen.
    @ViewBuilder private var imageTab: some View {
        if let display = store.selected {
            displaySelector(display)
            Group {
                brightness(display)
                color(display)
                if display.contrast != nil || display.volume != nil { hardware(display) }
                profiles(display)
            }.disabled(store.loading || store.controlsBlocked || display.disconnected)
            synchronization.disabled(store.loading || store.controlsBlocked)
        } else {
            emptyState.disabled(store.loading || store.controlsBlocked)
        }
    }

    /// Every way of turning screens off, from all of them to a single one.
    @ViewBuilder private var powerTab: some View {
        sectionTitle("TODAS LAS PANTALLAS")
        allDisplaysPower.disabled(store.loading || store.controlsBlocked)
        sectionTitle("UNA SOLA PANTALLA")
        if store.displays.isEmpty {
            Text("No hay pantallas disponibles.").font(.system(size: 10)).foregroundStyle(secondary)
        }
        ForEach(store.displays) { display in displayPower(display) }
        sectionTitle("TAPA CERRADA")
        LidAwakeControl().quickCard()
    }

    /// Recovery, start at login and the list of shortcuts.
    @ViewBuilder private var moreTab: some View {
        sectionTitle("SI TE QUEDAS SIN IMAGEN")
        recovery.quickCard()
        sectionTitle("MONITORES")
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "display").font(.system(size: 12)).foregroundStyle(amber)
            Text(store.externalMonitorSummary).font(.system(size: 10)).foregroundStyle(.white.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }.quickCard()
        sectionTitle("INICIO")
        loginItemControls.quickCard()
        sectionTitle("ATAJOS")
        VStack(alignment: .leading, spacing: 7) {
            shortcut("⌃⌥⌘R", "Recuperar la imagen")
            shortcut("⌃⌥⌘D", "Desconectar o reconectar la integrada")
            if store.allowExternalDisconnect { shortcut("⌃⌥⌘E", "Desconectar o reconectar el monitor externo") }
            shortcut("⌃⌥⌘ − / +", "Brillo de la pantalla bajo el cursor")
        }.quickCard()
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 8, weight: .medium, design: .monospaced))
            .tracking(1.3).foregroundStyle(amber).padding(.top, 4)
    }

    private func shortcut(_ keys: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text(keys).font(.system(size: 10, design: .monospaced)).foregroundStyle(amber)
                .frame(width: 78, alignment: .leading)
            Text(text).font(.system(size: 10)).foregroundStyle(.white.opacity(0.8))
            Spacer(minLength: 0)
        }
    }

    private var allDisplaysPower: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Apagar pantallas · Mac activo", isOn: Binding(
                get: { store.displaysSleepEnabled },
                set: { store.setDisplaysSleepEnabled($0) }
            ))
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12, weight: .medium))
            .disabled(store.loading || store.controlsBlocked)
            .accessibilityLabel("Apagar todas las pantallas y mantener el Mac activo")
            Text("Se apagan en 2 s y el Mac sigue trabajando. Vuelven con una tecla, el trackpad o el ratón.")
                .font(.system(size: 9)).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true)
            Button("¿Te pide la contraseña al volver? Cámbialo en Ajustes…") { store.openLockScreenSettings() }
                .buttonStyle(.link).font(.system(size: 9))
                .help("Abre Ajustes del Sistema → Pantalla de bloqueo. La app no cambia ese ajuste.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(13)
        .background(amber.opacity(0.06), in: RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(amber.opacity(0.14), lineWidth: 1))
    }

    /// One card per screen. Every switch reads the same way: on means off.
    private func displayPower(_ display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: display.builtIn ? "laptopcomputer" : "display").foregroundStyle(amber)
                Text(display.name).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(display.builtIn ? "⌃⌥⌘D" : (store.allowExternalDisconnect ? "⌃⌥⌘E" : "")).font(.system(size: 9, design: .monospaced)).foregroundStyle(secondary)
            }
            if display.builtIn || display.disconnected || store.allowExternalDisconnect {
                DisconnectControl(display: display)
            }
            if !display.disconnected {
                if display.builtIn || store.allowExternalDisconnect { Divider().overlay(Color.white.opacity(0.035)) }
                Toggle("Poner en negro", isOn: Binding(
                    get: { isCurrent(display) && current(display).blackedOut },
                    set: { black in
                        guard isCurrent(display) else { return }
                        store.setScreenEnabled(id: display.id, identity: display.stableID, enabled: !black)
                    }
                ))
                .toggleStyle(.switch).controlSize(.mini).font(.system(size: 11))
                .disabled(store.loading || store.restoring || store.controlsBlocked || display.suspended)
                .accessibilityLabel("Poner en negro \(display.name)")
                Text(display.suspended ? "Enciende el monitor con su botón físico y vuelve a detectar." :
                     (display.blackoutHasTimeout || (store.visibleCount <= 1 && !display.blackedOut)
                      ? "Solo oculta el contenido; la luz sigue encendida. Vuelve en 60 s, con un clic o Escape."
                      : "Solo oculta el contenido; la luz sigue encendida. Vuelve con un clic o Escape."))
                    .font(.system(size: 9)).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true)
                if display.powerSupported && !display.builtIn {
                    HStack {
                        Text("Apagado físico por DDC").font(.system(size: 10)).foregroundStyle(secondary)
                        Spacer(minLength: 0)
                        Button("Suspender…") { ui.pendingPower = (display.id, display.stableID) }
                            .font(.system(size: 10))
                            .disabled(display.suspended || display.blackedOut || store.visibleCount < 2 || store.loading || store.restoring || store.controlsBlocked)
                    }
                }
            }
        }.quickCard()
    }

    private var recovery: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Pulsa ⌃⌥⌘R, o desenchufa y enchufa el monitor externo dos veces.", systemImage: "arrow.uturn.backward")
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
            if store.recoveryCycles > 0 {
                Text("Recuperación por monitor externo: \(store.recoveryCycles) de 2 ciclos").font(.system(size: 9)).foregroundStyle(amber)
            }
            brightnessRecoveryControls()
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.max.fill").font(.system(size: 20)).foregroundStyle(amber)
            VStack(alignment: .leading, spacing: 3) {
                Text("ScreensControl").font(.system(size: 14, weight: .semibold))
                Text(tab.subtitle).font(.system(size: 8, weight: .medium, design: .monospaced))
                    .tracking(1.5).foregroundStyle(secondary)
            }
            Spacer()
            Button { store.refresh() } label: {
                if store.loading { ProgressView().controlSize(.small) }
                else { Image(systemName: "arrow.clockwise") }
            }
            .buttonStyle(.plain).foregroundStyle(secondary)
            .disabled(store.loading || store.controlsBlocked)
            .help("Volver a detectar pantallas")
            .accessibilityLabel("Detectar pantallas")
        }
        .padding(.horizontal, 18).padding(.vertical, 15)
        .background(Color.black.opacity(0.18))
    }

    private func displaySelector(_ display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PANTALLA SELECCIONADA").font(.system(size: 8, weight: .medium, design: .monospaced))
                .tracking(1.1).foregroundStyle(secondary)
            HStack(spacing: 9) {
                Image(systemName: display.builtIn ? "laptopcomputer" : "display").foregroundStyle(amber)
                Picker("Pantalla", selection: $store.selectedID) {
                    ForEach(store.displays) { item in
                        Text(item.name).tag(Optional(item.id))
                    }
                }
                .pickerStyle(.menu).labelsHidden().accessibilityLabel("Pantalla que quieres controlar")
                Spacer(minLength: 0)
            }
            if !display.disconnected {
                HStack(spacing: 6) {
                    Text(display.backend.rawValue)
                    Text("·")
                    Text(display.resolution)
                    if display.suspended { Text("· Suspendido").foregroundStyle(amber) }
                    else if display.blackedOut { Text("· En negro").foregroundStyle(amber) }
                }.font(.system(size: 9)).foregroundStyle(secondary)
            }
        }
    }

    private func brightnessRecoveryControls() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Recuperar: pulsa subir brillo 3 veces en 2 s.", systemImage: "sun.max")
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.8))
            if store.brightnessRecoveryStatus == .active {
                Label("Recuperación con tecla de brillo activa", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 9)).foregroundStyle(Color.green.opacity(0.85))
            } else if store.brightnessRecoveryStatus == .standby {
                Label("Tecla de recuperación lista", systemImage: "checkmark.circle")
                    .font(.system(size: 9)).foregroundStyle(Color.green.opacity(0.85))
                Text("Sólo escucha la tecla mientras todas las pantallas están apagadas, y 30 s después.")
                    .font(.system(size: 9)).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true)
            } else if store.brightnessRecoveryStatus == .inactive || store.brightnessRecoveryStatus == .permissionRequired {
                HStack(spacing: 12) {
                    Button("Activar tecla de recuperación") { store.enableBrightnessRecovery() }
                    Button("Permiso de teclado") { store.openBrightnessRecoverySettings() }
                        .buttonStyle(.link)
                }.font(.system(size: 9)).controlSize(.small)
                Text("macOS requiere Monitorización de entrada. Sólo se observa la tecla de brillo, y sólo con todas las pantallas apagadas.")
                    .font(.system(size: 9)).foregroundStyle(secondary).fixedSize(horizontal: false, vertical: true)
            } else if store.brightnessRecoveryStatus == .unavailable {
                Text("La tecla de recuperación no está disponible; usa teclado/ratón, el monitor externo o ⌃⌥⌘R.")
                    .font(.system(size: 9)).foregroundStyle(amber).fixedSize(horizontal: false, vertical: true)
                Button("Reintentar") { store.enableBrightnessRecovery() }.font(.system(size: 9))
            }
        }
    }

    private func brightness(_ display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            title("Brillo", symbol: "sun.max", value: percent(display.settings.brightness))
            Slider(value: Binding(
                get: { current(display).settings.brightness },
                set: { value in
                    guard isCurrent(display) else { return }
                    store.setBrightness(display.id, value: value)
                }
            ), in: 0...1, onEditingChanged: { store.sliderEditingChanged(id: display.id, control: "Brillo", isEditing: $0) })
            .accessibilityLabel("Brillo de \(display.name)")
            .disabled(display.suspended || (display.backend == .software && !display.gammaSupported))
            Text(display.backend == .software ? "Atenuación visual; no cambia la retroiluminación." : "Brillo físico de la pantalla.")
                .font(.system(size: 9)).foregroundStyle(secondary)
        }.quickCard()
    }

    private func color(_ display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            title("Temperatura", symbol: "circle.lefthalf.filled", value: "\(Int(display.settings.temperature)) K")
            Slider(value: colorBinding(display, \.temperature), in: 2500...10000, step: 50,
                   onEditingChanged: { store.sliderEditingChanged(id: display.id, control: "Color y atenuación", isEditing: $0) })
                .accessibilityLabel("Temperatura de color de \(display.name)")
            HStack { Text("Cálida"); Spacer(); Text("6500 K · neutra"); Spacer(); Text("Fría") }
                .font(.system(size: 8)).foregroundStyle(secondary)
            Divider().overlay(Color.white.opacity(0.035))
            title("Atenuación adicional", symbol: "moon", value: percent(display.settings.softwareDimming))
            Slider(value: colorBinding(display, \.softwareDimming), in: 0.1...1,
                   onEditingChanged: { store.sliderEditingChanged(id: display.id, control: "Color y atenuación", isEditing: $0) })
                .accessibilityLabel("Atenuación adicional de \(display.name)")
            DisclosureGroup(isExpanded: $ui.rgbExpanded) {
                VStack(spacing: 12) {
                    channel("Rojo", color: .red, display: display, key: \.red)
                    channel("Verde", color: .green, display: display, key: \.green)
                    channel("Azul", color: .blue, display: display, key: \.blue)
                }.padding(.top, 12)
            } label: { Text("Balance RGB").font(.system(size: 11)) }
            Text(display.gammaSupported ? "Ajustes visuales por gamma, sin calibración ICC." : "Los controles de color no están disponibles en esta pantalla.")
                .font(.system(size: 9)).foregroundStyle(secondary)
        }
        .disabled(!display.gammaSupported || display.suspended)
        .quickCard()
    }

    private func channel(_ name: String, color: Color, display: DisplayItem, key: WritableKeyPath<DisplaySettings, Double>) -> some View {
        VStack(spacing: 6) {
            HStack {
                Text(name).foregroundStyle(color.opacity(0.85))
                Spacer()
                Text(percent(display.settings[keyPath: key])).foregroundStyle(secondary)
            }.font(.system(size: 10))
            Slider(value: colorBinding(display, key), in: 0.1...1,
                   onEditingChanged: { store.sliderEditingChanged(id: display.id, control: "Color y atenuación", isEditing: $0) })
                .tint(color.opacity(0.85)).accessibilityLabel("Canal \(name) de \(display.name)")
        }
    }

    private func hardware(_ display: DisplayItem) -> some View {
        VStack(spacing: 13) {
            if let contrast = display.contrast {
                vcp("Contraste", symbol: "circle.righthalf.filled", display: display, value: contrast, code: 0x12)
            }
            if let volume = display.volume {
                vcp("Volumen", symbol: "speaker.wave.2", display: display, value: volume, code: 0x62)
            }
        }.disabled(display.suspended).quickCard()
    }

    private func vcp(_ name: String, symbol: String, display: DisplayItem, value: Double, code: UInt8) -> some View {
        VStack(spacing: 8) {
            title(name, symbol: symbol, value: percent(value))
            Slider(value: Binding(
                get: { (code == 0x12 ? current(display).contrast : current(display).volume) ?? value },
                set: { requested in
                    guard isCurrent(display) else { return }
                    store.setVCP(display.id, code: code, value: requested)
                }
            ), in: 0...1, onEditingChanged: { store.sliderEditingChanged(id: display.id, control: name, isEditing: $0) })
            .accessibilityLabel("\(name) de \(display.name)")
        }
    }

    private func profiles(_ display: DisplayItem) -> some View {
        HStack {
            Label("Perfiles", systemImage: "square.stack").font(.system(size: 11))
            Spacer()
            Picker("Aplicar perfil", selection: Binding(
                get: { store.activePreset(for: display) },
                set: { presetID in
                    guard store.canApplyPreset(to: display) else { return }
                    if let presetID {
                        if let preset = store.presets.first(where: { $0.id == presetID }) {
                            store.applyPreset(preset)
                        }
                    } else {
                        store.clearPreset()
                    }
                }
            )) {
                Text("Sin perfil").tag(nil as UUID?)
                ForEach(store.presets) { preset in
                    Text("\(preset.name) · \(percent(preset.settings.brightness))").tag(Optional(preset.id))
                }
            }
            .pickerStyle(.menu).labelsHidden()
            .font(.system(size: 11))
            .disabled(!store.canApplyPreset(to: display))
            .accessibilityLabel("Aplicar un perfil a \(display.name)")
        }.quickCard()
    }

    private var synchronization: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $store.syncEnabled) {
                Label("Sincronizar brillo", systemImage: "link").font(.system(size: 11))
            }
            .toggleStyle(.switch).controlSize(.small).disabled(!store.hasSyncSource)
            Text(store.displays.contains(where: { $0.disconnected && $0.builtIn }) ? "La sincronización está en pausa mientras la integrada está desconectada." :
                 (store.hasSyncSource ? "Los externos siguen el porcentaje del MacBook." : "Necesita una pantalla integrada con brillo nativo."))
                .font(.system(size: 9)).foregroundStyle(secondary)
        }.quickCard()
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(store.loading ? "Buscando pantallas…" : "No hay pantallas disponibles", systemImage: "display")
                .font(.system(size: 13, weight: .medium))
            Text("Abre la app para revisar la conexión y la compatibilidad de tus monitores.")
                .font(.system(size: 11)).foregroundStyle(secondary)
            Button("Abrir ScreensControl", action: openApp)
        }.frame(maxWidth: .infinity, minHeight: 160, alignment: .leading)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                if store.loading || store.restoring { ProgressView().controlSize(.mini) }
                Text(store.status).font(.system(size: 9)).foregroundStyle(secondary).lineLimit(2)
            }
            HStack {
                Button { store.restore() } label: {
                    Label("Restaurar todo", systemImage: "arrow.uturn.backward")
                }
                .disabled(store.restoring)
                .help("Recuperar los valores anteriores a esta sesión · ⌃⌥⌘R")
                Spacer()
                Button("Abrir app", action: openApp)
                Button(action: quitApp) { Image(systemName: "power") }
                    .help("Salir y restaurar las pantallas")
                    .accessibilityLabel("Salir y restaurar")
            }.font(.system(size: 10)).buttonStyle(.plain)
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(Color.black.opacity(0.18))
    }

    private var loginItemControls: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Abrir al iniciar sesión", isOn: Binding(
                get: { loginItem.enabled },
                set: { loginItem.setEnabled($0) }
            ))
            .toggleStyle(.switch).controlSize(.mini).font(.system(size: 10))
            .disabled(loginItem.demo || loginItem.busy)
            .accessibilityLabel("Abrir ScreensControl al iniciar sesión")
            Text("Sin ventana ni icono en el Dock").font(.system(size: 9)).foregroundStyle(secondary)
            if loginItem.demo {
                Text("La demostración no cambia el inicio automático.")
                    .font(.system(size: 9)).foregroundStyle(secondary)
            } else if loginItem.busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Actualizando inicio de sesión…").font(.system(size: 9)).foregroundStyle(secondary)
                }
            } else if loginItem.requiresApproval {
                Text("Pendiente de aprobación en Ajustes.")
                    .font(.system(size: 9)).foregroundStyle(amber)
                HStack(spacing: 12) {
                    Button("Abrir Ajustes") { loginItem.openSettings() }
                    Button("Cancelar solicitud") { loginItem.setEnabled(false) }
                }.font(.system(size: 9)).buttonStyle(.link)
            }
            if let error = loginItem.error {
                Text(error).font(.system(size: 9)).foregroundStyle(amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func title(_ text: String, symbol: String, value: String) -> some View {
        HStack {
            Label(text, systemImage: symbol).font(.system(size: 11, weight: .medium))
            Spacer()
            Text(value).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(amber)
        }
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }
    private func isCurrent(_ display: DisplayItem) -> Bool {
        store.displays.contains { $0.id == display.id && $0.stableID == display.stableID }
    }
    private func current(_ display: DisplayItem) -> DisplayItem {
        store.displays.first { $0.id == display.id && $0.stableID == display.stableID } ?? display
    }
    private func colorBinding(_ display: DisplayItem, _ key: WritableKeyPath<DisplaySettings, Double>) -> Binding<Double> {
        Binding(
            get: { current(display).settings[keyPath: key] },
            set: { value in
                guard isCurrent(display), !current(display).suspended else { return }
                store.setColor(display.id) { $0[keyPath: key] = value }
            }
        )
    }
}

private enum QuickTab: String, CaseIterable {
    case image, power, more

    var title: String {
        switch self {
        case .image: return "Imagen"
        case .power: return "Apagar"
        case .more: return "Más"
        }
    }
    var symbol: String {
        switch self {
        case .image: return "sun.max"
        case .power: return "power"
        case .more: return "ellipsis.circle"
        }
    }
    var subtitle: String {
        switch self {
        case .image: return "BRILLO, COLOR Y PERFILES"
        case .power: return "APAGAR Y DESCONECTAR"
        case .more: return "RECUPERACIÓN, INICIO Y ATAJOS"
        }
    }
    var help: String {
        switch self {
        case .image: return "Brillo, color y perfiles de cada pantalla"
        case .power: return "Apagar todas las pantallas, desconectar una o trabajar con la tapa cerrada"
        case .more: return "Recuperar la imagen, abrir al iniciar sesión y atajos"
        }
    }
}

private final class QuickControlsState: ObservableObject {
    @Published var rgbExpanded = false
    @Published var pendingPower: (id: UInt32, identity: String)?
}

private extension View {
    func quickCard() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(13)
            .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11))
    }
}
