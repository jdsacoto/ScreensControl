import Darwin
import Foundation
import ScreenCore

/// Local, bounded, private and atomic persistence. All accesses are serialized by
/// HardwareSession. O_NOFOLLOW is used at every directory and at the file leaf.
final class RecoveryJournalFile {
    let url: URL
    private let leaf: String
    private let directoryComponents: [String]
    private let maximumBytes: Int
    private let discardedLeaf = "recovery-discarded-v1.json"
    private let temporaryLeaf = ".recovery-write-v1.tmp"

    static func defaultURL() throws -> URL {
        guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            throw RecoveryJournalError.invalidLocation
        }
        // Foundation can rewrite /private/var back to its /var alias when a
        // target exists. Resolve the trusted system-provided base with POSIX.
        var canonical = [CChar](repeating: 0, count: Int(PATH_MAX))
        let base = realpath(support.path, &canonical) == nil ? support : URL(fileURLWithPath: String(cString: canonical), isDirectory: true)
        return base.appendingPathComponent("ScreensControl", isDirectory: true)
            .appendingPathComponent("recovery-v1.json", isDirectory: false)
    }

    init(url: URL, maximumBytes: Int = RecoveryJournalDocument.maximumBytes) throws {
        self.maximumBytes = maximumBytes
        let path = url.path
        guard url.isFileURL, (url.host ?? "").isEmpty, url.user == nil, url.password == nil,
              url.port == nil, url.query == nil, url.fragment == nil,
              path.hasPrefix("/"), path != "/", !path.contains("\0"),
              path.utf8.count < Int(PATH_MAX), !path.contains("//"), !path.hasSuffix("/"),
              !path.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == "." || $0 == ".." }) else {
            throw RecoveryJournalError.invalidLocation
        }
        self.url = url
        leaf = url.lastPathComponent
        directoryComponents = url.deletingLastPathComponent().path.split(separator: "/").map(String.init)
        guard !leaf.isEmpty, leaf != discardedLeaf, leaf != temporaryLeaf else { throw RecoveryJournalError.invalidLocation }
    }

    func load() throws -> RecoveryJournalDocument? {
        try loadData().map(RecoveryJournalDocument.decode)
    }

    func loadData() throws -> Data? {
        guard let directory = try openDirectory(create: false) else { return nil }
        defer { close(directory) }
        try lock(directory, exclusive: false)
        defer { _ = flock(directory, LOCK_UN) }
        return try loadData(in: directory)
    }

    func save(_ document: RecoveryJournalDocument) throws {
        try saveData(document.encoded(), checking: { data in
            if let data, try RecoveryJournalDocument.decode(data).sessionID != document.sessionID {
                throw RecoveryJournalError.differentSession
            }
        })
    }

    /// The optional operation runs only after the record is durable and while
    /// the directory is still locked. A failed operation rolls back the record.
    func saveData(_ data: Data, checking: (Data?) throws -> Void, afterCommit: () throws -> Void = {}) throws {
        guard data.count <= maximumBytes else { throw RecoveryJournalError.invalidDocument }
        guard let directory = try openDirectory(create: true) else { throw RecoveryJournalError.ioFailure }
        defer { close(directory) }
        try lock(directory, exclusive: true)
        defer { _ = flock(directory, LOCK_UN) }
        try checking(loadData(in: directory))
        // A crash before rename cannot have reached a monitor mutation. Reuse
        // one strictly validated staging name rather than accumulating orphans.
        try removeUncommittedTemporary(in: directory)
        let temporary = temporaryLeaf
        let descriptor = openat(directory, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard descriptor >= 0 else { throw RecoveryJournalError.ioFailure }
        var renamed = false
        defer {
            close(descriptor)
            if !renamed { _ = unlinkat(directory, temporary, 0) }
        }
        guard fchmod(descriptor, mode_t(0o600)) == 0 else { throw RecoveryJournalError.ioFailure }
        try data.withUnsafeBytes { buffer in
            var offset = 0
            while offset < buffer.count {
                let count = Darwin.write(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { throw RecoveryJournalError.ioFailure }
                offset += count
            }
        }
        guard fsync(descriptor) == 0,
              renameat(directory, temporary, directory, leaf) == 0 else { throw RecoveryJournalError.ioFailure }
        renamed = true
        guard fsync(directory) == 0 else { throw RecoveryJournalError.ioFailure }
        do {
            try afterCommit()
        } catch {
            guard unlinkat(directory, leaf, 0) == 0, fsync(directory) == 0 else { throw RecoveryJournalError.ioFailure }
            throw error
        }
    }

    func remove(sessionID: UUID) throws {
        try removeData { data in
            guard try RecoveryJournalDocument.decode(data).sessionID == sessionID else {
                throw RecoveryJournalError.differentSession
            }
        }
    }

    func removeData(ifMissing: () throws -> Void = {}, checking: (Data) throws -> Void) throws {
        guard let directory = try openDirectory(create: false) else { return try ifMissing() }
        defer { close(directory) }
        try lock(directory, exclusive: true)
        defer { _ = flock(directory, LOCK_UN) }
        try removeUncommittedTemporary(in: directory)
        guard let existing = try loadData(in: directory) else { return try ifMissing() }
        try checking(existing)
        guard unlinkat(directory, leaf, 0) == 0, fsync(directory) == 0 else { throw RecoveryJournalError.ioFailure }
    }

    /// Explicit discard retains at most one private copy, including malformed
    /// JSON. Symlinks, hard links, other owners and oversized files are refused.
    /// Never read or follow an invalid source merely to let controls continue.
    func quarantine() throws {
        guard let directory = try openDirectory(create: true) else { throw RecoveryJournalError.ioFailure }
        defer { close(directory) }
        try lock(directory, exclusive: true)
        defer { _ = flock(directory, LOCK_UN) }
        let descriptor = openat(directory, leaf, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else {
            if errno == ENOENT { return }
            throw RecoveryJournalError.unsafeFile
        }
        defer { close(descriptor) }
        var source = stat()
        guard fstat(descriptor, &source) == 0 else { throw RecoveryJournalError.unsafeFile }
        guard isOwnedRegularFile(source), source.st_size >= 0,
              source.st_size <= maximumBytes else { throw RecoveryJournalError.unsafeFile }
        // Narrow access only during this explicit discard, never while reading.
        guard fchmod(descriptor, mode_t(0o600)) == 0 else { throw RecoveryJournalError.unsafeFile }
        var checked = stat()
        guard fstat(descriptor, &checked) == 0, checked.st_ino == source.st_ino,
              checked.st_dev == source.st_dev, isSafeFile(checked) else { throw RecoveryJournalError.unsafeFile }
        var previous = stat()
        if fstatat(directory, discardedLeaf, &previous, AT_SYMLINK_NOFOLLOW) == 0 {
            guard isSafeFile(previous) else { throw RecoveryJournalError.unsafeFile }
        } else if errno != ENOENT { throw RecoveryJournalError.unsafeFile }
        guard fsync(descriptor) == 0,
              renameat(directory, leaf, directory, discardedLeaf) == 0,
              fsync(directory) == 0 else { throw RecoveryJournalError.ioFailure }
    }

    private func openDirectory(create: Bool) throws -> Int32? {
        var descriptor = open("/", O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw RecoveryJournalError.ioFailure }
        do {
            for component in directoryComponents {
                var next = openat(descriptor, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                if next < 0, errno == ENOENT, create {
                    guard mkdirat(descriptor, component, mode_t(0o700)) == 0 || errno == EEXIST else { throw RecoveryJournalError.ioFailure }
                    next = openat(descriptor, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
                }
                if next < 0, errno == ENOENT, !create { close(descriptor); return nil }
                guard next >= 0 else { throw RecoveryJournalError.invalidLocation }
                close(descriptor)
                descriptor = next
            }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_uid == geteuid() else { throw RecoveryJournalError.unsafeFile }
            if create {
                guard fchmod(descriptor, mode_t(0o700)) == 0 else { throw RecoveryJournalError.unsafeFile }
            } else {
                guard info.st_mode & mode_t(0o777) == mode_t(0o700) else { throw RecoveryJournalError.unsafeFile }
            }
            return descriptor
        } catch {
            close(descriptor)
            throw error
        }
    }

    private func loadData(in directory: Int32) throws -> Data? {
        let descriptor = openat(directory, leaf, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else {
            if errno == ENOENT { return nil }
            throw RecoveryJournalError.unsafeFile
        }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, isSafeFile(info) else { throw RecoveryJournalError.unsafeFile }
        var bytes = [UInt8](repeating: 0, count: maximumBytes + 1)
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeMutableBytes { buffer in
                Darwin.read(descriptor, buffer.baseAddress!.advanced(by: offset), buffer.count - offset)
            }
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw RecoveryJournalError.ioFailure }
            if count == 0 { break }
            offset += count
        }
        guard offset <= maximumBytes else { throw RecoveryJournalError.invalidDocument }
        return Data(bytes.prefix(offset))
    }

    /// Directory locking covers the ownership check and atomic replacement as
    /// one transaction across processes; no lock file is written during init.
    private func lock(_ descriptor: Int32, exclusive: Bool) throws {
        guard flock(descriptor, (exclusive ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            throw RecoveryJournalError.ioFailure
        }
    }

    private func removeUncommittedTemporary(in directory: Int32) throws {
        var info = stat()
        if fstatat(directory, temporaryLeaf, &info, AT_SYMLINK_NOFOLLOW) < 0 {
            if errno == ENOENT { return }
            throw RecoveryJournalError.unsafeFile
        }
        guard isSafeFile(info), unlinkat(directory, temporaryLeaf, 0) == 0 else { throw RecoveryJournalError.unsafeFile }
    }

    private func isOwnedRegularFile(_ info: stat) -> Bool {
        info.st_mode & S_IFMT == S_IFREG && info.st_uid == geteuid() && info.st_nlink == 1
    }

    private func isSafeFile(_ info: stat) -> Bool {
        isOwnedRegularFile(info) && info.st_mode & mode_t(0o777) == mode_t(0o600) &&
            info.st_size >= 0 && info.st_size <= maximumBytes
    }
}
