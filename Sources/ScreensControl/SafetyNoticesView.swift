import ScreenCore
import SwiftUI

/// Recovery actions remain available while ordinary display controls are blocked.
struct SafetyNoticesView: View {
    @EnvironmentObject var store: DisplayStore
    @State private var confirmDiscard = false
    private let amber = Color(red: 1, green: 0.64, blue: 0.30)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let seconds = store.disconnectTrialSeconds {
                VStack(alignment: .leading, spacing: 8) {
                    Label(store.disconnectedTitle, systemImage: store.disconnectedIsBuiltIn ? "laptopcomputer" : "display")
                        .font(.system(size: 12, weight: .semibold))
                    Text(seconds > 0 ? "Se reconectará en \(seconds) s. Puedes conservar la desconexión para esta sesión."
                                     : "La reconexión automática está pendiente.")
                        .font(.system(size: 11)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 14) {
                        Button("Conservar") { store.confirmBuiltInDisconnect() }
                            .disabled(seconds == 0 || store.shuttingDown)
                        Button("Reconectar ahora") { store.setBuiltInDisconnected(false) }
                            .disabled(store.shuttingDown)
                    }.font(.system(size: 11))
                }
                .padding(12).background(amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            }
            if store.externalReconnectFailed {
                VStack(alignment: .leading, spacing: 8) {
                    Label("No se pudo reconectar el monitor", systemImage: "display.trianglebadge.exclamationmark")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Se seguirá intentando. Si quitaste su cable mientras estaba desconectado, olvídalo y vuelve a enchufarlo.")
                        .font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
                    Button("Olvidar monitor") { store.forgetDisconnectedExternal() }
                        .font(.system(size: 11)).disabled(store.shuttingDown)
                }
                .padding(12).background(amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            }
            if store.pendingRecovery != nil {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Recuperación pendiente", systemImage: "arrow.uturn.backward.circle")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Recupera la imagen y los ajustes seguros antes de continuar. No se restaurarán entradas de vídeo ni estados de apagado.")
                        .font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
                    if let reason = store.pendingRecovery?.errorMessage {
                        Text(reason).font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
                    }
                    HStack(spacing: 14) {
                        Button("Recuperar imagen") { store.recoverPreviousSession() }
                        Button("Descartar…") { confirmDiscard = true }
                    }.font(.system(size: 11)).disabled(store.restoring || store.shuttingDown)
                    if store.restoring { ProgressView().controlSize(.small) }
                }
                .padding(12).background(amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            }
            if !store.darkAdjustmentNames.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Ajuste muy oscuro · vuelta automática", systemImage: "sun.min")
                        .font(.system(size: 11, weight: .semibold))
                    Text("\(store.darkAdjustmentNames.joined(separator: ", ")): a los 15 s se solicitará recuperar un ajuste visible. Para apagar la iluminación usa el control de pantallas apagadas.")
                        .font(.system(size: 10)).fixedSize(horizontal: false, vertical: true)
                    Button("Revertir ahora") { store.revertDarkAdjustments() }.font(.system(size: 11))
                }
                .padding(12).background(amber.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            }
        }
        .foregroundStyle(amber)
        .alert("Descartar recuperación guardada", isPresented: $confirmDiscard) {
            Button("Cancelar", role: .cancel) { }
            Button("Descartar", role: .destructive) { store.discardPreviousSession() }
        } message: {
            Text("Se olvidarán los valores anteriores guardados. Las pantallas conservarán sus ajustes actuales. Esta acción no cambia la entrada de vídeo ni apaga monitores.")
        }
    }
}

/// The real disconnection of one screen, built-in or external.
struct DisconnectControl: View {
    @EnvironmentObject var store: DisplayStore
    let display: DisplayItem

    var body: some View {
        let reason = store.disconnectBlockedReason(for: display)
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Desconectar pantalla", isOn: Binding(
                get: { display.disconnected },
                set: { store.setDisplayDisconnected(display, $0) }
            ))
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12, weight: .medium))
            .disabled(reason != nil)
            .accessibilityLabel("Desconectar \(display.name)")
            Text(display.builtIn ? "macOS deja de usar esta pantalla; las ventanas pasan al monitor externo"
                                 : "El monitor se queda sin señal y se apaga; las ventanas pasan a la otra pantalla")
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let reason {
                Text(reason).font(.system(size: 10)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !display.builtIn {
                Toggle("Encenderlo al tocar teclado, trackpad o ratón", isOn: $store.wakeOnInputEnabled)
                    .toggleStyle(.checkbox).font(.system(size: 10))
                    .help("Tras 5 s sin tocar nada, la primera tecla o movimiento vuelve a conectar el monitor.")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Keeps the Mac running with the lid closed; see LidAwakeController.
struct LidAwakeControl: View {
    @EnvironmentObject var lidAwake: LidAwakeController

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Toggle("Mac activo con la tapa cerrada", isOn: Binding(
                    get: { lidAwake.enabled },
                    set: { lidAwake.setEnabled($0) }
                ))
                .toggleStyle(.switch).controlSize(.small).font(.system(size: 12, weight: .medium))
                .disabled(lidAwake.busy)
                if lidAwake.busy { ProgressView().controlSize(.mini) }
            }
            Text("macOS pide tu contraseña de administrador. El reposo normal vuelve al apagar el switch, al salir de la app, cuando la batería llega al \(LidAwakePolicy.minimumBatteryPercent) % y si el Mac se calienta.")
                .font(.system(size: 10)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text("No lo guardes en una funda con este modo encendido.")
                .font(.system(size: 10)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            if lidAwake.leftover {
                Text("El reposo quedó desactivado de una sesión anterior.")
                    .font(.system(size: 10)).foregroundStyle(.orange)
                Button("Devolver el reposo normal…") { lidAwake.restoreNormalSleep() }
                    .font(.system(size: 10)).disabled(lidAwake.busy)
            }
            if let message = lidAwake.message {
                Text(message).font(.system(size: 10)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
