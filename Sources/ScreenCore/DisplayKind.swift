/// The virtual output macOS creates when the last physical screen goes offline
/// reports the four-character vendor code 'unkn'. Pixel size, model and serial
/// are deliberately ignored: real monitors can report the same values.
public enum DisplayKind: Equatable, Sendable {
    case builtIn, external, placeholder

    public init(isBuiltIn: Bool, vendor: UInt32) {
        if isBuiltIn {
            self = .builtIn
        } else {
            self = vendor == 0x756E6B6E ? .placeholder : .external
        }
    }
}
