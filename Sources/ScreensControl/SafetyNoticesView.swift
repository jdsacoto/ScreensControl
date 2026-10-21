import SwiftUI

/// Recovery actions remain available while ordinary display controls are blocked.
struct SafetyNoticesView: View {
    @EnvironmentObject var store: DisplayStore
    @State private var confirmDiscard = false
    private let amber = Color(red: 1, green: 0.64, blue: 0.30)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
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
