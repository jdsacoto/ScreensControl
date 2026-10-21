import CoreGraphics
import Darwin
import Foundation

/// Opt-in diagnostics for manually checking slider cadence. No display writes.
/// Place a regular `.enable-control-trace` file beside the app before launching.
enum ControlTrace {
    private static let directory = Bundle.main.bundleURL.deletingLastPathComponent()
    private static let markerURL = directory.appendingPathComponent(".enable-control-trace")
    private static let outputURL = directory.appendingPathComponent(".control-trace.jsonl")
    private static let lock = NSLock()
    private static let sessionId = UUID().uuidString
    private static let maximumLineBytes = 16 * 1024
    private static let maximumLogBytes: off_t = 16 * 1024 * 1024

    static let enabled: Bool = {
        var attributes = stat()
        guard lstat(markerURL.path, &attributes) == 0 else { return false }
        // lstat inspects the entry itself, so a symlink is never accepted.
        return attributes.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG)
    }()

    static func record(
        event: String,
        control: String,
        displayID: UInt32,
        values: [String: Double] = [:],
        success: Bool? = nil
    ) {
        guard enabled,
              event.utf8.count <= 128, control.utf8.count <= 128,
              values.count <= 64,
              values.keys.allSatisfy({ $0.utf8.count <= 64 }) else { return }

        lock.lock()
        defer { lock.unlock() }

        var payload: [String: Any] = [
            "systemUptime": ProcessInfo.processInfo.systemUptime,
            "processID": ProcessInfo.processInfo.processIdentifier,
            "sessionId": sessionId,
            "event": event,
            "control": control,
            "displayID": displayID,
            "values": values.filter { $0.value.isFinite }
        ]
        if let success { payload["success"] = success }
        guard var line = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              line.count < maximumLineBytes else { return }
        line.append(0x0A)

        // NONBLOCK also avoids hanging if an existing path is a FIFO. NOFOLLOW
        // and fstat reject a replaced symlink, device, socket, or non-owned file.
        let descriptor = open(outputURL.path, O_APPEND | O_CREAT | O_WRONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, mode_t(0o600))
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        var attributes = stat()
        guard fstat(descriptor, &attributes) == 0,
              attributes.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              attributes.st_uid == geteuid(),
              attributes.st_nlink == 1,
              attributes.st_size >= 0,
              attributes.st_size <= maximumLogBytes - off_t(line.count),
              fchmod(descriptor, mode_t(0o600)) == 0 else { return }

        line.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < bytes.count {
                let count = Darwin.write(descriptor, base.advanced(by: offset), bytes.count - offset)
                if count > 0 { offset += count }
                else if count < 0 && errno == EINTR { continue }
                else { return }
            }
        }
    }

    /// Samples the current gamma table without capturing/restoring or mutating it.
    static func readback(displayID: UInt32) -> [String: Double] {
        guard CGDisplayIsOnline(displayID) != 0 else { return [:] }
        let capacity = CGDisplayGammaTableCapacity(displayID)
        guard capacity > 1, capacity <= 65_536 else { return [:] }
        var red = [CGGammaValue](repeating: 0, count: Int(capacity))
        var green = red
        var blue = red
        var sampleCount: UInt32 = 0
        guard CGGetDisplayTransferByTable(displayID, capacity, &red, &green, &blue, &sampleCount) == .success,
              sampleCount > 1, sampleCount <= capacity else { return [:] }
        let middle = Int(sampleCount) / 2
        let tail = Int(sampleCount) - 1
        return [
            "sampleCount": Double(sampleCount),
            "redMid": Double(red[middle]),
            "greenMid": Double(green[middle]),
            "blueMid": Double(blue[middle]),
            "redTail": Double(red[tail]),
            "greenTail": Double(green[tail]),
            "blueTail": Double(blue[tail])
        ].filter { $0.value.isFinite }
    }
}
