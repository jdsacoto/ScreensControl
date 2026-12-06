import CoreGraphics
import Darwin
import ScreenCore

/// DisplayServices is a private system framework: resolve symbols at runtime and
/// fail closed if Apple changes it. No entitlement, root helper or injection.
public final class NativeBrightness {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private let handle: UnsafeMutableRawPointer?
    private let getValue: Get?
    private let setValue: Set?

    public init() {
        let h = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY | RTLD_LOCAL)
        handle = h
        getValue = h.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: Get.self) }
        setValue = h.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: Set.self) }
    }

    deinit { if let handle { dlclose(handle) } }

    public func read(_ displayID: UInt32) -> Double? {
        guard let getValue, setValue != nil else { return nil }
        var value: Float = 0
        guard getValue(displayID, &value) == 0, value.isFinite, value >= 0, value <= 1 else { return nil }
        return Double(value)
    }

    public func write(_ displayID: UInt32, value: Double) -> Bool {
        guard value.isFinite, let setValue, DisplayKind.current(displayID) != .placeholder else { return false }
        return setValue(displayID, Float(min(1, max(0, value)))) == 0
    }
}
