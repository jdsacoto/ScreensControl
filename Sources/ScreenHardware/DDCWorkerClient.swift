import Darwin
import Foundation

enum DDCWorkerRunResult: Equatable {
    case completed(Data, status: Int32)
    case timedOut
    case invalidOutput
    case failed
}

/// Confined to the caller's hardware queue. A failed child opens a short circuit
/// breaker, so probing several VCP controls cannot multiply a timeout.
final class DDCWorkerClient {
    typealias Runner = (Data, TimeInterval) -> DDCWorkerRunResult
    private let run: Runner
    private let now: () -> TimeInterval
    private let timeout: TimeInterval
    private let cooldown: TimeInterval
    private var retryAfter: TimeInterval = 0

    init(timeout: TimeInterval = 1.5, cooldown: TimeInterval = 5,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         runner: Runner? = nil) {
        self.timeout = timeout.isFinite && timeout > 0 ? min(timeout, 10) : 1.5
        self.cooldown = cooldown.isFinite && cooldown >= 0 ? min(cooldown, 60) : 5
        self.now = now
        let processRunner = DDCWorkerProcessRunner(executableURL: Bundle.main.executableURL)
        run = runner ?? processRunner.run
    }

    func request(_ operation: DDCWorkerRequest.Operation, displayID: UInt32, identity: String,
                 code: UInt8? = nil, value: UInt16? = nil) -> DDCWorkerReply? {
        guard now() >= retryAfter else { return nil }
        let request = DDCWorkerRequest(operation: operation, displayID: displayID, identity: identity, code: code, value: value)
        guard request.isValid, let data = try? JSONEncoder().encode(request), data.count <= DDCWorker.maximumMessageBytes else { return nil }
        guard case .completed(let output, status: 0) = run(data, timeout),
              output.count <= DDCWorker.maximumMessageBytes,
              let reply = try? JSONDecoder().decode(DDCWorkerReply.self, from: output),
              reply.isValid(for: request) else {
            retryAfter = now() + cooldown
            return nil
        }
        return reply
    }
}

/// Launches only the current executable in production, without a shell, elevated
/// privileges, inherited DYLD variables, or a reusable external helper. The only
/// signal sent targets this Process's own still-running child. Never wait for a
/// wedged kernel call to return after the deadline.
final class DDCWorkerProcessRunner {
    let executableURL: URL?
    let arguments: [String]
    private var retiringProcess: Process?

    init(executableURL: URL?, arguments: [String] = ["--ddc-worker"]) {
        self.executableURL = executableURL; self.arguments = arguments
    }

    func run(_ input: Data, timeout: TimeInterval) -> DDCWorkerRunResult {
        guard let executableURL, input.count <= DDCWorker.maximumMessageBytes,
              timeout.isFinite, timeout > 0 else { return .failed }
        // SIGKILL cannot make an uninterruptible kernel wait finish immediately.
        // Retain that child and never accumulate replacements behind a bad driver.
        if let retiringProcess, retiringProcess.isRunning { return .failed }
        retiringProcess = nil
        let process = Process()
        let incoming = Pipe()
        let outgoing = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        process.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "C", "LC_ALL": "C"]
        process.standardInput = incoming
        process.standardOutput = outgoing
        process.standardError = FileHandle.nullDevice
        defer {
            try? incoming.fileHandleForWriting.close()
            try? incoming.fileHandleForReading.close()
            try? outgoing.fileHandleForReading.close()
            try? outgoing.fileHandleForWriting.close()
        }
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        do { try process.run() } catch { return .failed }
        // The request fits in an empty pipe. Suppress SIGPIPE on this descriptor
        // if a crashed/rejected child exits before its request has been written.
        guard fcntl(incoming.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else { stop(process); return .failed }
        do {
            try incoming.fileHandleForReading.close()
            try outgoing.fileHandleForWriting.close()
            try incoming.fileHandleForWriting.write(contentsOf: input)
            try incoming.fileHandleForWriting.close()
        } catch { stop(process); return .failed }
        let descriptor = outgoing.fileHandleForReading.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else { stop(process); return .failed }
        var output = Data()
        var bytes = [UInt8](repeating: 0, count: 1_024)
        var reachedEOF = false
        while true {
            while !reachedEOF {
                let count = Darwin.read(descriptor, &bytes, bytes.count)
                if count > 0 {
                    guard output.count + count <= DDCWorker.maximumMessageBytes else { stop(process); return .invalidOutput }
                    output.append(contentsOf: bytes.prefix(count))
                } else if count == 0 { reachedEOF = true }
                else if errno == EINTR { continue }
                else if errno == EAGAIN || errno == EWOULDBLOCK { break }
                else { stop(process); return .failed }
            }
            if !process.isRunning && reachedEOF { return .completed(output, status: process.terminationStatus) }
            let remaining = deadline - ProcessInfo.processInfo.systemUptime
            guard remaining > 0 else { stop(process); return .timedOut }
            var descriptorState = pollfd(fd: descriptor, events: Int16(POLLIN | POLLHUP), revents: 0)
            // A closed stdout must not turn the wait for process exit into a spin.
            if reachedEOF { descriptorState.fd = -1 }
            let milliseconds = Int32(min(20, max(1, remaining * 1_000)))
            _ = poll(&descriptorState, 1, milliseconds)
        }
    }

    private func stop(_ process: Process) {
        if process.isRunning {
            _ = kill(process.processIdentifier, SIGKILL)
            retiringProcess = process
        }
    }
}
