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
                    Label("Pantalla integrada desconectada", systemImage: "laptopcomputer")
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

struct BuiltInDisconnectControl: View {
    @EnvironmentObject var store: DisplayStore
    let display: DisplayItem

    var body: some View {
        let reason = store.builtInDisconnectBlockedReason
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Desconectar pantalla", isOn: Binding(
                get: { display.disconnected },
                set: { store.setBuiltInDisconnected($0) }
            ))
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12, weight: .medium))
            .disabled(reason != nil)
            Text("macOS deja de usar esta pantalla; las ventanas pasan al monitor externo")
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let reason {
                Text(reason).font(.system(size: 10)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
