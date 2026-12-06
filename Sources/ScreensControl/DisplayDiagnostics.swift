import Foundation
import ScreenCore

struct DisplayDiagnostics {
    let id: UInt32
    let builtIn: Bool
    let vendor, model, serial: UInt32
    let pixelWidth, pixelHeight: Int
    let physicalSizeMM: CGSize

    func report(probe: () -> [String: Any]) -> [String: Any] {
        let placeholder = DisplayKind(isBuiltIn: builtIn, vendor: vendor) == .placeholder
        var fields: [String: Any] = [
            "id": id, "builtIn": builtIn, "vendor": vendor, "model": model, "serial": serial,
            "resolutionPixels": ["width": pixelWidth, "height": pixelHeight],
            "physicalSizeMM": ["width": physicalSizeMM.width, "height": physicalSizeMM.height],
            "placeholder": placeholder
        ]
        if placeholder {
            fields["name"] = "Pantalla de relleno"
        } else {
            fields["name"] = builtIn ? "Pantalla integrada" : "Monitor \(id)"
            fields.merge(probe()) { metadata, _ in metadata }
        }
        return fields
    }
}
