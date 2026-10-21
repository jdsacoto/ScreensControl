/// Decodes the system-defined auxiliary-control event without interpreting any
/// other media key as brightness-up. This parser performs no event interception.
public enum BrightnessMediaKeyEvent: Equatable, Sendable {
    case down(isRepeat: Bool)
    case up

    public static func decode(subtype: Int16, data1: Int) -> BrightnessMediaKeyEvent? {
        guard subtype == 8 else { return nil }
        // AppKit transports a 32-bit packed value in a machine-sized Int. Ignore
        // sign extension or any unrelated upper bits before extracting fields.
        let packed = UInt32(truncatingIfNeeded: data1)
        let key = packed >> 16
        guard key == 2 else { return nil }
        let flags = packed & 0xFFFF
        let state = (flags >> 8) & 0xFF
        switch state {
        case 0x0A: return .down(isRepeat: flags & 0x01 != 0)
        case 0x0B: return .up
        default: return nil
        }
    }
}
