import CoreGraphics
import Darwin
import Foundation
import IOKit
import ScreenCore

// The IOAVService transport and framebuffer association are adapted from m1ddc:
// https://github.com/waydabber/m1ddc (MIT, Copyright (c) 2021 waydabber).
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

public struct DDCValue: Codable, Equatable, Sendable {
    public let current: UInt16
    public let maximum: UInt16

    public init(current: UInt16, maximum: UInt16) {
        self.current = current
        self.maximum = maximum
    }
}

/// DDC/CI for Apple Silicon's physical display connections.
/// Call this synchronous class on a serial background queue, never the UI thread.
/// It deliberately does not fall back to the first available monitor when a
/// requested display cannot be matched. Unsupported/ambiguous connections fail.
public final class DDCController {
    private typealias CreateInfo = @convention(c) (UInt32) -> Unmanaged<CFDictionary>?
    private typealias CreateAVService = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias I2COperation = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> Int32

    private let coreDisplayHandle: UnsafeMutableRawPointer?
    private let ioKitHandle: UnsafeMutableRawPointer?
    private let createInfo: CreateInfo?
    private let createService: CreateAVService?
    private let readI2C: I2COperation?
    private let writeI2C: I2COperation?
    private let worker: DDCWorkerClient?
    private let expectedIdentity: String?

    public convenience init() { self.init(direct: false, expectedIdentity: nil) }

    /// Direct transport is reserved for the short-lived worker process. The GUI
    /// never loads these private I/O entry points or waits inside their calls.
    init(direct: Bool, expectedIdentity: String?) {
        worker = direct ? nil : DDCWorkerClient()
        self.expectedIdentity = expectedIdentity
        guard direct else {
            coreDisplayHandle = nil; ioKitHandle = nil
            createInfo = nil; createService = nil; readI2C = nil; writeI2C = nil
            return
        }
        // These private entry points are optional. New macOS versions can remove
        // them; absence must disable hardware controls instead of preventing launch.
        let core = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY | RTLD_LOCAL)
        let io = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL)
        coreDisplayHandle = core
        ioKitHandle = io
        createInfo = Self.symbol("CoreDisplay_DisplayCreateInfoDictionary", in: core, as: CreateInfo.self)
        createService = Self.symbol("IOAVServiceCreateWithService", in: io, as: CreateAVService.self)
        readI2C = Self.symbol("IOAVServiceReadI2C", in: io, as: I2COperation.self)
        writeI2C = Self.symbol("IOAVServiceWriteI2C", in: io, as: I2COperation.self)
    }

    deinit {
        if let coreDisplayHandle { dlclose(coreDisplayHandle) }
        if let ioKitHandle { dlclose(ioKitHandle) }
    }

    /// The physical I/O route exists. Probe individual VCP codes with `read`
    /// before enabling a control; an I/O route alone does not imply VCP support.
    public func supports(displayID: UInt32) -> Bool {
        if let worker {
            guard let identity = DisplayIdentity.controllable(displayID) else { return false }
            return worker.request(.supports, displayID: displayID, identity: identity)?.success == true
        }
        if let expectedIdentity, DisplayIdentity.current(displayID) != expectedIdentity { return false }
        return transport(for: displayID) != nil
    }

    public func read(displayID: UInt32, code: UInt8) -> DDCValue? {
        if let worker {
            guard let identity = DisplayIdentity.controllable(displayID),
                  let reply = worker.request(.read, displayID: displayID, identity: identity, code: code),
                  reply.success else { return nil }
            return reply.value
        }
        guard let identity = DisplayIdentity.current(displayID), expectedIdentity == nil || identity == expectedIdentity,
              let transport = transport(for: displayID), let readI2C, let writeI2C else { return nil }
        for _ in 0..<2 {
            guard DisplayIdentity.current(displayID) == identity else { return nil }
            var request = Self.readRequest(code: code)
            let sent = request.withUnsafeMutableBytes {
                writeI2C(transport.service, transport.address, 0x51, $0.baseAddress!, UInt32($0.count))
            }
            guard sent == KERN_SUCCESS else { continue }
            // A number of monitors and HDMI bridge chips need at least 50 ms.
            usleep(50_000)
            var response = [UInt8](repeating: 0, count: 12)
            let received = response.withUnsafeMutableBytes {
                readI2C(transport.service, transport.address, 0x51, $0.baseAddress!, UInt32($0.count))
            }
            if received == KERN_SUCCESS, DisplayIdentity.current(displayID) == identity,
               let value = Self.parseReply(response, code: code) { return value }
            usleep(20_000)
        }
        return nil
    }

    /// Brightness, contrast and volume are checked with a subsequent VCP read.
    /// Input/power are sent once because they can remove the DDC channel. For
    /// those commands success means accepted for sending, not verified or awake.
    public func write(displayID: UInt32, code: UInt8, value: UInt16) -> Bool {
        if let worker {
            guard let identity = DisplayIdentity.controllable(displayID) else { return false }
            return worker.request(.write, displayID: displayID, identity: identity, code: code, value: value)?.success == true
        }
        guard let identity = DisplayIdentity.current(displayID), expectedIdentity == nil || identity == expectedIdentity,
              let transport = transport(for: displayID), let writeI2C else { return false }
        var request = Self.writeRequest(code: code, value: value)
        for _ in 0..<Self.writeCycleCount(code: code) {
            usleep(10_000)
            guard DisplayIdentity.controllable(displayID) == identity else { return false }
            let result = request.withUnsafeMutableBytes {
                writeI2C(transport.service, transport.address, 0x51, $0.baseAddress!, UInt32($0.count))
            }
            guard result == KERN_SUCCESS else { return false }
        }
        if Self.requiresReadback(code: code) {
            guard DisplayIdentity.current(displayID) == identity,
                  let response = read(displayID: displayID, code: code),
                  DisplayIdentity.current(displayID) == identity else { return false }
            return Self.matchesReadback(requested: value, response: response)
        }
        return true
    }

    // MARK: Pure packet operations (also usable by unit tests)

    static func writeCycleCount(code: UInt8) -> Int { [UInt8(0x60), 0xD6].contains(code) ? 1 : 2 }

    static func requiresReadback(code: UInt8) -> Bool { [UInt8(0x10), 0x12, 0x62].contains(code) }

    static func matchesReadback(requested: UInt16, response: DDCValue) -> Bool {
        // Tolerate one hardware step of rounding, but never treat missing ranges
        // or a monitor clamping above its maximum as a verified write.
        response.maximum > 0 && requested <= response.maximum && response.current <= response.maximum &&
            abs(Int(response.current) - Int(requested)) <= 1
    }

    static func readRequest(code: UInt8) -> [UInt8] {
        let data: [UInt8] = [0x82, 0x01, code]
        return data + [data.reduce(UInt8(0x6E), ^)]
    }

    static func writeRequest(code: UInt8, value: UInt16) -> [UInt8] {
        let data: [UInt8] = [0x84, 0x03, code, UInt8(value >> 8), UInt8(value & 0xFF)]
        return data + [data.reduce(UInt8(0x6E ^ 0x51), ^)]
    }

    static func parseReply(_ bytes: [UInt8], code: UInt8) -> DDCValue? {
        // Get VCP Feature Reply: source, length, opcode, result, VCP,
        // type, maximum MSB/LSB, current MSB/LSB, checksum.
        guard bytes.count >= 11, bytes[0] == 0x6E,
              bytes[1] == 0x88, bytes[2] == 0x02,
              bytes[3] == 0, bytes[4] == code,
              bytes.prefix(11).reduce(UInt8(0x50), ^) == 0 else { return nil }
        let maximum = UInt16(bytes[6]) << 8 | UInt16(bytes[7])
        let current = UInt16(bytes[8]) << 8 | UInt16(bytes[9])
        return DDCValue(current: current, maximum: maximum)
    }

    // MARK: Match a CoreGraphics display to a physical DCP service

    private struct Transport {
        let service: CFTypeRef
        let address: UInt32
    }

    private func transport(for displayID: UInt32) -> Transport? {
        #if arch(arm64)
        guard DisplayKind.current(displayID) == .external, CGDisplayIsOnline(displayID) != 0,
              let createInfo, let createService, readI2C != nil, writeI2C != nil,
              let info = createInfo(displayID)?.takeRetainedValue() as NSDictionary?,
              let location = info["IODisplayLocation"] as? String else { return nil }

        let adapter = IORegistryEntryCopyFromPath(kIOMainPortDefault, location as CFString)
        guard adapter != 0 else { return nil }
        defer { IOObjectRelease(adapter) }
        var wantedID: UInt64 = 0
        guard IORegistryEntryGetRegistryEntryID(adapter, &wantedID) == KERN_SUCCESS else { return nil }
        var adapterParent: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(adapter, kIOServicePlane, &adapterParent) == KERN_SUCCESS else { return nil }
        let displayNode = Self.registryName(adapterParent).split(separator: "@").first.map(String.init) ?? ""
        IOObjectRelease(adapterParent)
        guard !displayNode.isEmpty else { return nil }

        // IOService's preorder groups each physical framebuffer with its DCP
        // proxies. Match the framebuffer's exact registry identity, then accept
        // exactly one External proxy before the next framebuffer. Never use
        // name/serial heuristics: identical displays are common.
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != 0 else { return nil }
        defer { IOObjectRelease(root) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryCreateIterator(root, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var inRequestedFramebuffer = false
        var candidates: [Transport] = []

        while true {
            let entry = IOIteratorNext(iterator)
            guard entry != 0 else { break }
            defer { IOObjectRelease(entry) }
            let name = Self.registryName(entry)
            if IOObjectConformsTo(entry, "IOMobileFramebuffer") != 0 || name == "AppleCLCD2" || name == "IOMobileFramebufferShim" {
                if inRequestedFramebuffer { break }
                var entryID: UInt64 = 0
                inRequestedFramebuffer = IORegistryEntryGetRegistryEntryID(entry, &entryID) == KERN_SUCCESS && entryID == wantedID
                continue
            }
            guard inRequestedFramebuffer, name == "DCPAVServiceProxy",
                  Self.property("Location", of: entry) as? String == "External",
                  let service = createService(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }
            var parent: io_registry_entry_t = 0
            var address: UInt32 = 0x37
            guard IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent) == KERN_SUCCESS else { continue }
            let proxyDisplayNode = Self.registryName(parent).split(separator: ":").first.map(String.init) ?? ""
            if Self.property("EPICProviderClass", of: parent) as? String == "AppleDCPMCDP29XX" { address = 0xB7 }
            IOObjectRelease(parent)
            // Require both associations to agree. Unknown future registry
            // layouts lose DDC support instead of risking the wrong display.
            guard proxyDisplayNode == displayNode else { continue }
            candidates.append(Transport(service: service, address: address))
        }
        return candidates.count == 1 ? candidates[0] : nil
        #else
        // Intel uses IOFramebuffer/IOI2C rather than IOAVService. Keep the app
        // functional with its native/software controls until that transport exists.
        return nil
        #endif
    }

    private static func property(_ key: String, of entry: io_registry_entry_t) -> CFTypeRef? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    private static func registryName(_ entry: io_registry_entry_t) -> String {
        var buffer = [CChar](repeating: 0, count: 128)
        guard IORegistryEntryGetName(entry, &buffer) == KERN_SUCCESS else { return "" }
        return String(cString: buffer)
    }

    private static func symbol<T>(_ name: String, in handle: UnsafeMutableRawPointer?, as type: T.Type) -> T? {
        guard let handle, let symbol = dlsym(handle, name) else { return nil }
        return unsafeBitCast(symbol, to: type)
    }
}

/// CGDirectDisplayID is only a session handle and can be recycled after hotplug.
/// Keep the system display UUID with every restoration snapshot.
public enum DisplayIdentity {
    enum Comparison: Equatable { case match, offline, replaced }

    private typealias CreateUUID = @convention(c) (UInt32) -> Unmanaged<CFUUID>?
    private static let createUUID: CreateUUID? = {
        // SDK exposure differs across macOS versions. Keep this optional and
        // retain framework handles for the process lifetime of the function.
        for path in ["/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
                     "/System/Library/Frameworks/ColorSync.framework/ColorSync"] {
            if let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL),
               let symbol = dlsym(handle, "CGDisplayCreateUUIDFromDisplayID") {
                return unsafeBitCast(symbol, to: CreateUUID.self)
            }
        }
        return nil
    }()

    public static func current(_ id: UInt32) -> String? {
        guard CGDisplayIsOnline(id) != 0, let createUUID,
              let uuid = createUUID(id)?.takeRetainedValue(),
              let string = CFUUIDCreateString(nil, uuid) else { return nil }
        return string as String
    }

    /// A virtual fallback can have a UUID and may reuse a former display handle.
    static func controllable(_ id: UInt32) -> String? {
        guard DisplayKind.current(id) != .placeholder else { return nil }
        return current(id)
    }

    static func compare(expected: String, current: String?) -> Comparison {
        guard let current else { return .offline }
        return current == expected ? .match : .replaced
    }
}
