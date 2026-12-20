import SwiftUI
import AppKit
import ScreenCore
import ScreenHardware

private let accent = Color(red: 1, green: 0.64, blue: 0.30)
private let muted = Color.white.opacity(0.46)
private let card = Color.white.opacity(0.045)

struct ContentView: View {
    @EnvironmentObject var store: DisplayStore
    @EnvironmentObject var loginItem: LoginItemController
    @StateObject private var ui = ViewState()

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 228)
            Rectangle().fill(Color.white.opacity(0.07)).frame(width: 1)
            VStack(spacing: 0) {
                header
                SafetyNoticesView().padding(.horizontal, 28)
                if let display = store.selected {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            if store.demo { demoBanner }
                            globalPowerCard
                            displayHero(display)
                            if display.builtIn || display.disconnected || store.allowExternalDisconnect {
                                DisconnectControl(display: display)
                                    .padding(20).background(card, in: RoundedRectangle(cornerRadius: 14))
                            }
                            Group {
                                brightnessCard(display)
                                colorCard(display)
                                if display.contrast != nil || display.volume != nil || display.input != nil { hardwareCard(display) }
                                presetsCard(display)
                                powerCard(display)
                            }.disabled(store.loading || store.controlsBlocked || display.disconnected)
                            if let error = store.error { errorBanner(error) }
                        }
                        .padding(28)
                    }
                } else {
                    globalPowerCard.padding(.horizontal, 28).padding(.top, 18)
                    emptyState
                }
                footer
            }
        }
        .frame(minWidth: 950, minHeight: 730)
        .background(Color(red: 0.065, green: 0.075, blue: 0.09))
        .preferredColorScheme(.dark)
        .tint(accent)
        .alert("Guardar perfil", isPresented: $ui.savingPreset) {
            TextField("Nombre del perfil", text: $ui.presetName)
            Button("Cancelar", role: .cancel) { }
            Button("Guardar") { store.savePreset(name: ui.presetName); ui.presetName = "" }
        } message: { Text("Guarda el brillo, la temperatura y los ajustes RGB de esta pantalla.") }
        .alert("Suspender monitor por DDC", isPresented: Binding(get: { ui.pendingPower != nil }, set: { if !$0 { ui.pendingPower = nil } })) {
            Button("Cancelar", role: .cancel) { ui.pendingPower = nil }
            Button("Suspender monitor", role: .destructive) { if let target = ui.pendingPower { store.suspend(target.id, identity: target.identity) }; ui.pendingPower = nil }
        } message: {
            Text("El monitor puede dejar de aceptar comandos DDC. Para volver a encenderlo quizá debas usar su botón físico. Mantendremos otra pantalla visible.")
        }
        .alert("Cambiar entrada de vídeo", isPresented: Binding(get: { ui.pendingInput != nil }, set: { if !$0 { ui.pendingInput = nil } })) {
            Button("Cancelar", role: .cancel) { ui.pendingInput = nil }
            Button("Cambiar entrada") { if let input = ui.pendingInput { store.switchInput(input.id, identity: input.identity, input: input.value) }; ui.pendingInput = nil }
        } message: {
            Text("Si la entrada elegida no tiene señal, la pantalla quedará sin imagen. Es posible que tengas que volver a la entrada anterior con los botones del monitor.")
        }
        .sheet(isPresented: $ui.showInfo) { infoSheet }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "sun.max.fill").font(.system(size: 22)).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text("ScreensControl").font(.system(size: 15, weight: .semibold))
                    Text("TU ESPACIO, A TU LUZ").font(.system(size: 8, weight: .medium, design: .monospaced)).tracking(1.4).foregroundStyle(muted)
                }
            }.padding(.top, 34).padding(.bottom, 38).padding(.horizontal, 20)
            Text("PANTALLAS").font(.system(size: 10, weight: .semibold)).tracking(1.8).foregroundStyle(muted).padding(.horizontal, 22).padding(.bottom, 13)
            ForEach(store.displays) { display in
                Button { store.selectedID = display.id } label: {
                    HStack(spacing: 11) {
                        Image(systemName: display.builtIn ? "laptopcomputer" : "display").font(.system(size: 19)).frame(width: 25)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(display.name).font(.system(size: 12, weight: .medium)).lineLimit(2)
                            if !display.disconnected {
                                Text(display.builtIn ? "Integrada" : display.backend.rawValue).font(.system(size: 10)).foregroundStyle(muted)
                            }
                        }
                        Spacer(minLength: 0)
                        Circle().fill(display.disconnected || display.suspended || display.blackedOut ? Color.gray : accent).frame(width: 5, height: 5)
                    }
                    .foregroundStyle(store.selectedID == display.id ? Color.white : Color.white.opacity(0.58))
                    .padding(.horizontal, 13).padding(.vertical, 14)
                    .background(store.selectedID == display.id ? accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(store.selectedID == display.id ? accent.opacity(0.2) : .clear, lineWidth: 1))
                }.buttonStyle(.plain).padding(.horizontal, 10).padding(.bottom, 7)
            }
            Button { store.refresh() } label: { Label("Detectar pantallas", systemImage: "arrow.clockwise").font(.system(size: 11)) }
                .buttonStyle(.plain).foregroundStyle(muted).padding(.horizontal, 23).padding(.top, 18).disabled(store.loading)
            Spacer()
            VStack(alignment: .leading, spacing: 13) {
                loginItemControls
                Divider().overlay(.white.opacity(0.04))
                HStack { Image(systemName: "link"); Text("Sincronizar brillo"); Spacer(); Toggle("Sincronizar brillo", isOn: $store.syncEnabled).labelsHidden().toggleStyle(.switch).controlSize(.mini).disabled(!store.hasSyncSource) }
                    .font(.system(size: 11))
                Text(store.displays.contains(where: { $0.disconnected && $0.builtIn }) ? "La sincronización está en pausa mientras la integrada está desconectada." :
                     (store.hasSyncSource ? "Los monitores siguen el brillo de la pantalla del MacBook." : "Necesita una pantalla integrada con brillo nativo."))
                    .font(.system(size: 10)).foregroundStyle(muted).lineSpacing(3)
                Divider().overlay(.white.opacity(0.04))
                Button { ui.showInfo = true } label: { Label("Compatibilidad y atajos", systemImage: "info.circle").font(.system(size: 11)) }.buttonStyle(.plain).foregroundStyle(muted)
                HStack { Text("v0.8.4 (15) · PERSONAL").tracking(1.4); Spacer(); Circle().fill(Color.green.opacity(0.8)).frame(width: 5, height: 5); Text("Local") }.font(.system(size: 8, design: .monospaced)).foregroundStyle(muted)
            }.padding(20).background(Color.black.opacity(0.12))
        }.background(Color.black.opacity(0.14))
    }

    private var loginItemControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            Toggle("Abrir al iniciar sesión", isOn: Binding(
                get: { loginItem.enabled },
                set: { loginItem.setEnabled($0) }
            ))
            .toggleStyle(.switch).controlSize(.mini).font(.system(size: 10))
            .disabled(loginItem.demo || loginItem.busy)
            .accessibilityLabel("Abrir ScreensControl al iniciar sesión")
            Text("Sin ventana ni icono en el Dock").font(.system(size: 9)).foregroundStyle(muted)
            if loginItem.demo {
                Text("La demostración no cambia el inicio automático.")
                    .font(.system(size: 9)).foregroundStyle(muted)
            } else if loginItem.busy {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Actualizando inicio de sesión…").font(.system(size: 9)).foregroundStyle(muted)
                }
            } else if loginItem.requiresApproval {
                Text("Pendiente de aprobación en Ajustes.")
                    .font(.system(size: 9)).foregroundStyle(accent)
                HStack(spacing: 12) {
                    Button("Abrir Ajustes") { loginItem.openSettings() }
                    Button("Cancelar solicitud") { loginItem.setEnabled(false) }
                }.font(.system(size: 9)).buttonStyle(.link)
            }
            if let error = loginItem.error {
                Text(error).font(.system(size: 9)).foregroundStyle(accent)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var header: some View {
        HStack {
            Text("Control de pantallas").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.66))
            Spacer()
            Button { store.restore() } label: { Label("Restaurar todo", systemImage: "arrow.uturn.backward").font(.system(size: 11)) }
                .buttonStyle(.plain).foregroundStyle(muted).help("Recuperar los valores anteriores a esta sesión · Control + Opción + Comando + R")
        }.padding(.horizontal, 28).frame(height: 52).background(Color.white.opacity(0.015))
    }

    private var demoBanner: some View {
        HStack(spacing: 9) {
            Image(systemName: "play.rectangle")
            Text("DEMOSTRACIÓN").fontWeight(.semibold).tracking(1)
            Text("Los controles no modifican tus pantallas.").foregroundStyle(.white.opacity(0.6))
            Spacer()
        }.font(.system(size: 10)).foregroundStyle(accent).padding(12).background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
    }

    private var globalPowerCard: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("CONTROLES GLOBALES").font(.system(size: 8, weight: .medium, design: .monospaced))
                .tracking(1.5).foregroundStyle(accent)
            Toggle("Pantallas apagadas · Mac activo", isOn: Binding(
                get: { store.displaysSleepEnabled },
                set: { store.setDisplaysSleepEnabled($0) }
            ))
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 13, weight: .medium))
            .disabled(store.loading || store.controlsBlocked)
            .accessibilityLabel("Apagar todas las pantallas y mantener el Mac activo")
            Text("Apaga la iluminación en 2 s y mantiene el Mac trabajando. Para recuperar: teclado/ratón o desconectar y reconectar el monitor externo dos veces.")
                .font(.system(size: 10)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            Button("¿Te pide la contraseña al volver? Cámbialo en Ajustes…") { store.openLockScreenSettings() }
                .buttonStyle(.link).font(.system(size: 10))
            Divider().overlay(Color.white.opacity(0.04))
            LidAwakeControl()
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "display").font(.system(size: 12)).foregroundStyle(accent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(store.externalMonitorNames.count > 1 ? "Monitores externos" : "Monitor externo")
                        .font(.system(size: 9)).foregroundStyle(muted)
                    Text(store.externalMonitorSummary).font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if store.recoveryCycles > 0 {
                Text("Recuperación por monitor externo: \(store.recoveryCycles) de 2 ciclos").font(.system(size: 10)).foregroundStyle(accent)
            }
            brightnessRecoveryControls()
        }
        .padding(18)
        .background(accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(accent.opacity(0.14), lineWidth: 1))
    }

    private func brightnessRecoveryControls() -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Recuperar: pulsa subir brillo 3 veces en 2 s.", systemImage: "sun.max")
                .font(.system(size: 11)).foregroundStyle(.white.opacity(0.8))
            if store.brightnessRecoveryStatus == .active {
                Label("Recuperación con tecla de brillo activa", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 10)).foregroundStyle(Color.green.opacity(0.85))
            } else if store.brightnessRecoveryStatus == .standby {
                Label("Tecla de recuperación lista", systemImage: "checkmark.circle")
                    .font(.system(size: 10)).foregroundStyle(Color.green.opacity(0.85))
                Text("Sólo escucha la tecla mientras todas las pantallas están apagadas, y 30 s después.")
                    .font(.system(size: 9)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            } else if store.brightnessRecoveryStatus == .inactive || store.brightnessRecoveryStatus == .permissionRequired {
                HStack(spacing: 14) {
                    Button("Activar tecla de recuperación") { store.enableBrightnessRecovery() }
                    Button("Permiso de teclado") { store.openBrightnessRecoverySettings() }
                        .buttonStyle(.link)
                }.font(.system(size: 10)).controlSize(.small)
                Text("macOS requiere Monitorización de entrada. Sólo se observa la tecla de brillo, y sólo con todas las pantallas apagadas.")
                    .font(.system(size: 9)).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
            } else if store.brightnessRecoveryStatus == .unavailable {
                Text("La tecla de recuperación no está disponible; usa teclado/ratón, el monitor externo o ⌃⌥⌘R.")
                    .font(.system(size: 10)).foregroundStyle(accent).fixedSize(horizontal: false, vertical: true)
                Button("Reintentar") { store.enableBrightnessRecovery() }.font(.system(size: 10))
            }
        }
    }

    private func displayHero(_ display: DisplayItem) -> some View {
        HStack(spacing: 23) {
            ZStack {
                RoundedRectangle(cornerRadius: 15).fill(LinearGradient(colors: [accent.opacity(0.11), accent.opacity(0.015)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 102, height: 86)
                Image(systemName: display.builtIn ? "laptopcomputer" : "display").font(.system(size: 43, weight: .ultraLight)).foregroundStyle(accent)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(display.builtIn ? "TU PANTALLA INTEGRADA" : "TU MONITOR EXTERNO").font(.system(size: 9, weight: .medium)).tracking(2).foregroundStyle(accent)
                Text(display.name).font(.system(size: 25, weight: .medium)).lineLimit(2)
                if !display.disconnected {
                    HStack(spacing: 9) {
                        Text(display.resolution)
                        Text("·")
                        Text(display.backend.rawValue)
                        if display.isMain { Text("·"); Text("Principal") }
                    }.font(.system(size: 11)).foregroundStyle(muted)
                }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 5)
    }

    private func brightnessCard(_ display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Label("Brillo", systemImage: "sun.max").font(.system(size: 14, weight: .medium))
                Spacer()
                Text("\(Int(display.settings.brightness * 100))").font(.system(size: 34, weight: .light, design: .rounded)).foregroundStyle(accent)
                Text("%").font(.system(size: 14)).foregroundStyle(muted)
            }
            HStack(spacing: 15) {
                Image(systemName: "sun.min").foregroundStyle(muted)
                Slider(value: Binding(get: { display.settings.brightness }, set: { store.setBrightness(display.id, value: $0) }), in: 0...1, onEditingChanged: { store.sliderEditingChanged(id: display.id, control: "Brillo", isEditing: $0) })
                    .accessibilityLabel("Brillo de \(display.name)")
                    .disabled(display.suspended || (display.backend == .software && !display.gammaSupported))
                Image(systemName: "sun.max.fill").foregroundStyle(accent)
            }
            HStack {
                Text(display.backend == .software ? "Atenuación por software · no modifica la retroiluminación" : "Brillo físico · \(display.backend.rawValue)")
                Spacer()
                Text("⌃⌥⌘ − / +").font(.system(size: 10, design: .monospaced))
            }.font(.system(size: 10)).foregroundStyle(muted)
        }.padding(22).background(card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func colorCard(_ display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 21) {
            HStack { Label("Color y confort", systemImage: "circle.lefthalf.filled").font(.system(size: 14, weight: .medium)); Spacer(); Text("GAMMA POR SOFTWARE").font(.system(size: 8, weight: .medium)).tracking(1.3).foregroundStyle(muted) }
            VStack(alignment: .leading, spacing: 12) {
                HStack { Text("Temperatura"); Spacer(); Text("\(Int(display.settings.temperature)) K").foregroundStyle(accent).monospacedDigit() }.font(.system(size: 11))
                Slider(value: colorBinding(display, \.temperature), in: 2500...10000, step: 50, onEditingChanged: { store.sliderEditingChanged(id: display.id, control: "Color y atenuación", isEditing: $0) }).accessibilityLabel("Temperatura de color")
                HStack { Text("Cálida"); Spacer(); Text("Neutra · 6500 K"); Spacer(); Text("Fría") }.font(.system(size: 9)).foregroundStyle(muted)
            }
            HStack(spacing: 18) {
                channel("Rojo", color: .red.opacity(0.8), value: colorBinding(display, \.red))
                channel("Verde", color: .green.opacity(0.8), value: colorBinding(display, \.green))
                channel("Azul", color: .blue.opacity(0.8), value: colorBinding(display, \.blue))
            }
            Divider().overlay(Color.white.opacity(0.03))
            HStack(spacing: 17) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Atenuación adicional").font(.system(size: 11))
                    Text("Reduce la luz por debajo del mínimo físico").font(.system(size: 9)).foregroundStyle(muted)
                }.frame(width: 225, alignment: .leading)
                Slider(value: colorBinding(display, \.softwareDimming), in: 0.1...1, onEditingChanged: { store.sliderEditingChanged(id: display.id, control: "Color y atenuación", isEditing: $0) }).accessibilityLabel("Atenuación adicional")
                Text("\(Int(display.settings.softwareDimming * 100))%").font(.system(size: 10, design: .monospaced)).foregroundStyle(muted).frame(width: 37, alignment: .trailing)
            }
            if !display.gammaSupported { Text("macOS no expone tablas gamma para esta pantalla. Los ajustes de color no están disponibles.").font(.system(size: 10)).foregroundStyle(accent) }
        }
        .disabled(!display.gammaSupported || display.suspended)
        .padding(22).background(card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func channel(_ title: String, color: Color, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack { Circle().fill(color).frame(width: 5, height: 5); Text(title); Spacer(); Text("\(Int(value.wrappedValue * 100))%").foregroundStyle(muted) }.font(.system(size: 10))
            Slider(value: value, in: 0.1...1, onEditingChanged: { if let id = store.selectedID { store.sliderEditingChanged(id: id, control: "Color y atenuación", isEditing: $0) } }).tint(color).accessibilityLabel("Canal \(title)")
        }
    }

    private func colorBinding(_ display: DisplayItem, _ key: WritableKeyPath<DisplaySettings, Double>) -> Binding<Double> {
        Binding(get: { display.settings[keyPath: key] }, set: { value in store.setColor(display.id) { $0[keyPath: key] = value } })
    }

    private func hardwareCard(_ display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack { Label("Controles del monitor", systemImage: "slider.horizontal.3").font(.system(size: 14, weight: .medium)); Spacer(); Text("DDC / CI").font(.system(size: 9, design: .monospaced)).foregroundStyle(muted) }
            if let contrast = display.contrast { vcpSlider("Contraste", id: display.id, value: contrast, code: 0x12) }
            if let volume = display.volume { vcpSlider("Volumen", id: display.id, value: volume, code: 0x62) }
            if let input = display.input {
                HStack {
                    Text("Entrada de vídeo").font(.system(size: 11))
                    Spacer()
                    Menu {
                        Button("HDMI 1") { ui.pendingInput = (display.id, display.stableID, 0x11) }
                        Button("HDMI 2") { ui.pendingInput = (display.id, display.stableID, 0x12) }
                        Button("DisplayPort 1") { ui.pendingInput = (display.id, display.stableID, 0x0F) }
                        Button("DisplayPort 2") { ui.pendingInput = (display.id, display.stableID, 0x10) }
                        Button("USB-C (código estándar)") { ui.pendingInput = (display.id, display.stableID, 0x1B) }
                    } label: { Text(Self.inputName(input)).font(.system(size: 11)) }.fixedSize()
                }
                Text("Las entradas ofrecidas son códigos estándar; su disponibilidad depende del monitor.").font(.system(size: 9)).foregroundStyle(muted)
            }
        }.disabled(display.suspended).padding(22).background(card, in: RoundedRectangle(cornerRadius: 14))
    }

    private static func inputName(_ value: UInt16) -> String {
        [0x11: "HDMI 1", 0x12: "HDMI 2", 0x0F: "DisplayPort 1", 0x10: "DisplayPort 2", 0x1B: "USB-C"][Int(value)] ?? "Entrada \(value)"
    }

    private func vcpSlider(_ name: String, id: UInt32, value: Double, code: UInt8) -> some View {
        HStack(spacing: 14) {
            Text(name).font(.system(size: 11)).frame(width: 80, alignment: .leading)
            Slider(value: Binding(get: { value }, set: { store.setVCP(id, code: code, value: $0) }), in: 0...1, onEditingChanged: { store.sliderEditingChanged(id: id, control: name, isEditing: $0) }).accessibilityLabel(name)
            Text("\(Int(value * 100))%").font(.system(size: 10, design: .monospaced)).foregroundStyle(muted).frame(width: 38, alignment: .trailing)
        }
    }

    private func presetsCard(_ display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Tus perfiles", systemImage: "square.stack").font(.system(size: 14, weight: .medium))
                Spacer()
                Button { ui.savingPreset = true } label: { Label("Guardar actual", systemImage: "plus").font(.system(size: 10)) }.buttonStyle(.plain).foregroundStyle(accent)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 10)], spacing: 10) {
                presetButton(nil, for: display)
                    .help("Recuperar el brillo y el color anteriores al primer perfil de esta pantalla")
                ForEach(store.presets) { preset in
                    presetButton(preset, for: display)
                        .contextMenu { if !BuiltInPresets.all.contains(where: { $0.id == preset.id }) { Button("Eliminar perfil", role: .destructive) { store.deletePreset(preset) } } }
                }
            }.disabled(!store.canApplyPreset(to: display))
        }.padding(22).background(card, in: RoundedRectangle(cornerRadius: 14))
    }

    private func presetButton(_ preset: DisplayPreset?, for display: DisplayItem) -> some View {
        let selected = store.activePreset(for: display) == preset?.id
        let symbol: String
        switch preset?.name {
        case nil: symbol = "arrow.uturn.backward"
        case "Noche": symbol = "moon"
        case "Lectura": symbol = "book"
        default: symbol = "sun.horizon"
        }
        return Button {
            guard store.canApplyPreset(to: display) else { return }
            if let preset { store.applyPreset(preset) } else { store.clearPreset() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: selected ? "checkmark.circle.fill" : symbol)
                    .font(.system(size: 17, weight: .light)).foregroundStyle(accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(preset?.name ?? "Sin perfil").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                    Group {
                        if let preset {
                            Text("\(Int(preset.settings.brightness * 100))% · \(Int(preset.settings.temperature)) K")
                        } else {
                            Text(selected ? "Ajustes actuales" : "Ajustes previos")
                        }
                    }.font(.system(size: 8, design: .monospaced)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
            }
            .padding(13)
            .background(selected ? accent.opacity(0.1) : Color.white.opacity(0.035), in: RoundedRectangle(cornerRadius: 9))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func powerCard(_ display: DisplayItem) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Image(systemName: "power").font(.system(size: 21, weight: .light)).foregroundStyle(muted)
                VStack(alignment: .leading, spacing: 5) {
                    Text(display.suspended ? "Monitor suspendido" : "Contenido de esta pantalla").font(.system(size: 12, weight: .medium))
                    Text("Modo negro: sólo oculta el contenido, no apaga la iluminación.")
                        .font(.system(size: 9)).foregroundStyle(muted)
                    if !display.disconnected {
                        Text(display.suspended ? "Usa el botón físico y vuelve a detectar." :
                             (display.blackoutHasTimeout || (store.visibleCount <= 1 && !display.blackedOut) ? "Se reactivará en 60 s; clic o Escape para volver." : "Se mantiene hasta reactivarla; clic, Escape o ⌃⌥⌘R para volver."))
                            .font(.system(size: 9)).foregroundStyle(muted)
                    }
                }
                Spacer(minLength: 12)
                Toggle("Mostrar imagen", isOn: Binding(
                    get: {
                        guard let current = store.displays.first(where: { $0.id == display.id && $0.stableID == display.stableID }) else { return false }
                        return !current.blackedOut && !current.suspended && !current.disconnected
                    },
                    set: { enabled in
                        guard store.displays.contains(where: { $0.id == display.id && $0.stableID == display.stableID }) else { return }
                        store.setScreenEnabled(id: display.id, identity: display.stableID, enabled: enabled)
                    }
                ))
                .toggleStyle(.switch).controlSize(.small).font(.system(size: 11))
                .disabled(store.loading || store.restoring || display.suspended)
                .accessibilityLabel("Mostrar imagen en \(display.name)")
            }
            if display.powerSupported && !display.builtIn {
                Divider().overlay(Color.white.opacity(0.03))
                HStack {
                    Text("Apagado físico DDC").font(.system(size: 10)).foregroundStyle(muted)
                    Spacer()
                    Button("Suspender DDC") { ui.pendingPower = (display.id, display.stableID) }
                        .font(.system(size: 10))
                        .disabled(store.visibleCount < 2 || display.suspended || display.blackedOut || store.loading || store.restoring)
                }
            }
        }.padding(20).background(card, in: RoundedRectangle(cornerRadius: 14))
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if store.loading { ProgressView().controlSize(.mini) } else { Circle().fill(store.error == nil ? Color.green.opacity(0.8) : accent).frame(width: 5, height: 5) }
            Text(store.status).font(.system(size: 9)).lineLimit(2)
            Spacer()
            Text("⌃⌥⌘R · RECUPERAR").font(.system(size: 8, design: .monospaced)).tracking(0.8)
        }.foregroundStyle(muted).padding(.horizontal, 28).frame(height: 40).background(Color.black.opacity(0.13))
    }

    private func errorBanner(_ error: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
            Text(error).font(.system(size: 11)).lineSpacing(4)
            Spacer()
            Button { store.error = nil } label: { Image(systemName: "xmark") }.buttonStyle(.plain)
        }.foregroundStyle(accent).padding(16).background(accent.opacity(0.07), in: RoundedRectangle(cornerRadius: 10))
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "display.trianglebadge.exclamationmark").font(.system(size: 48, weight: .ultraLight)).foregroundStyle(accent)
            Text(store.loading ? "Buscando pantallas…" : "Conecta tu espacio").font(.system(size: 26, weight: .light))
            Text("No hay pantallas accesibles en esta sesión.\nAbre la app desde el escritorio del Mac con tus monitores conectados.")
                .font(.system(size: 12)).foregroundStyle(muted).multilineTextAlignment(.center).lineSpacing(5)
            Button("Volver a detectar") { store.refresh() }.disabled(store.loading)
            Button("Abrir demostración") { AppDelegate.openDemo() }.buttonStyle(.plain).foregroundStyle(accent).font(.system(size: 11))
            Spacer()
        }.frame(maxWidth: .infinity)
    }

    private var infoSheet: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Tu hardware decide el alcance").font(.system(size: 23, weight: .medium))
            Text("Brillo nativo Apple y DDC usan interfaces privadas del sistema. Si no están disponibles, la app ofrece atenuación gamma cuando macOS la permite.").font(.system(size: 12)).foregroundStyle(muted).lineSpacing(5)
            VStack(alignment: .leading, spacing: 11) {
                Label("⌃⌥⌘ R  ·  restaurar todas las pantallas", systemImage: "arrow.uturn.backward")
                Label("⌃⌥⌘ D  ·  desconectar o reconectar la integrada", systemImage: "laptopcomputer")
                Label("⌃⌥⌘ + / −  ·  brillo bajo el cursor", systemImage: "sun.max")
                Label("Pantalla negra: clic o Escape para recuperar", systemImage: "cursorarrow.click")
            }.font(.system(size: 12))
            Text("Activa DDC/CI en el menú del monitor. Docks, adaptadores, DisplayLink y HDR pueden limitar los controles. DDC externo en Intel está pendiente.").font(.system(size: 12)).foregroundStyle(muted).lineSpacing(5)
            Text("El color es una aproximación por gamma, sin calibración ICC. Night Shift y True Tone cambian la apariencia; otras apps que usan gamma pueden sobrescribir estos ajustes. Al salir se intentan restaurar los valores previos de esta sesión.").font(.system(size: 12)).foregroundStyle(muted).lineSpacing(5)
            HStack { Spacer(); Button("Entendido") { ui.showInfo = false }.keyboardShortcut(.defaultAction) }
        }.padding(30).frame(width: 560).preferredColorScheme(.dark)
    }
}

private final class ViewState: ObservableObject {
    @Published var presetName = ""
    @Published var savingPreset = false
    @Published var pendingPower: (id: UInt32, identity: String)?
    @Published var pendingInput: (id: UInt32, identity: String, value: UInt16)?
    @Published var showInfo = false
}
