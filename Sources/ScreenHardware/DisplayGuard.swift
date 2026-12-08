import Darwin
import Foundation
import ScreenCore

/// The child acknowledges the exact, still-online built-in before the parent may
/// disable it. EOF on its private stdin is an independent signal of parent death.
public enum DisplayGuard {
    fileprivate static let ready: UInt8 = 0x52 // R
    fileprivate static let stop: UInt8 = 0x51  // Q: already reconnected, quit

    static func run(arguments: [String], input: FileHandle, output: FileHandle,
                    canArm: (UInt32, UUID, Bool) -> Bool,
                    recover: (UInt32, UUID, Bool) -> Bool) -> Int32 {
        // An optional fourth argument marks an external monitor; without it the
        // target is the built-in panel, as in the guards of 0.8.0-0.8.2.
        let builtIn = arguments.count == 3
        guard builtIn || (arguments.count == 4 && arguments[3] == "external"),
              arguments[0] == "--display-guard",
              let id = UInt32(arguments[1]), id != 0, String(id) == arguments[1],
              arguments[2].utf8.count == 36, let identity = UUID(uuidString: arguments[2])
        else { return 64 }
        guard canArm(id, identity, builtIn) else { return 69 }
        do { try output.write(contentsOf: Data([ready])) } catch { return 74 }
        // One byte is the entire stop message, written atomically. On EOF, read
        // error or an unexpected byte, take the same fail-safe recovery path.
        if (try? input.read(upToCount: 1))?.first == stop { return 0 }
        return recover(id, identity, builtIn) ? 0 : 74
    }

    public static func runStandardIO(arguments: [String]) -> Int32 {
        _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
        return run(arguments: arguments, input: .standardInput, output: .standardOutput,
                   canArm: { id, identity, builtIn in
                       let backend = CoreGraphicsConnectionBackend()
                       return backend.isAvailable && backend.kind(id) == (builtIn ? .builtIn : .external) &&
                           backend.identity(id) == identity
                   }, recover: { id, identity, builtIn in
                       DisplayConnectionController().recoverFromGuard(displayID: id, identity: identity, isBuiltIn: builtIn)
                   })
    }
}

/// Owned by the parent on the same serial queue as display configuration.
/// Retain the writer until explicit stop; if the process vanishes the OS closes it.
public final class DisplayGuardProcess {
    private let executableURL: URL?
    private var process: Process?
    private var control: FileHandle?

    public convenience init() { self.init(executableURL: Bundle.main.executableURL) }
    init(executableURL: URL?) { self.executableURL = executableURL }

    public var isRunning: Bool { process?.isRunning == true }

    public func start(displayID: UInt32, identity: UUID, isBuiltIn: Bool = true) -> Bool {
        guard displayID != 0, !isRunning, let executableURL else { return false }
        let child = Process()
        let commands = Pipe()
        let replies = Pipe()
        let writer = commands.fileHandleForWriting
        // Other workers launched while this guard is alive must not inherit a
        // writer that would conceal the parent's death.
        guard fcntl(writer.fileDescriptor, F_SETFD, FD_CLOEXEC) == 0,
              fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { return false }
        child.executableURL = executableURL
        child.arguments = ["--display-guard", String(displayID), identity.uuidString] + (isBuiltIn ? [] : ["external"])
        child.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C", "LC_ALL": "C"]
        child.standardInput = commands
        child.standardOutput = replies
        child.standardError = FileHandle.nullDevice
        do { try child.run() } catch { return false }
        try? commands.fileHandleForReading.close()
        try? replies.fileHandleForWriting.close()
        defer { try? replies.fileHandleForReading.close() }
        guard Self.awaitReady(replies.fileHandleForReading), child.isRunning else {
            // The parent has not changed the configuration at this point.
            if child.isRunning { _ = kill(child.processIdentifier, SIGKILL) }
            try? writer.close()
            return false
        }
        control = writer
        process = child
        return true
    }

    public func stop() {
        if let control {
            try? control.write(contentsOf: Data([DisplayGuard.stop]))
            try? control.close()
        }
        control = nil
        process = nil
    }

    private static func awaitReady(_ input: FileHandle) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        var event = pollfd(fd: input.fileDescriptor, events: Int16(POLLIN), revents: 0)
        repeat {
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { return false }
            let result = poll(&event, 1, Int32(ceil(remaining * 1_000)))
            if result < 0, errno == EINTR { continue }
            guard result > 0, event.revents & Int16(POLLIN) != 0 else { return false }
            return (try? input.read(upToCount: 1))?.first == DisplayGuard.ready
        } while true
    }
}
