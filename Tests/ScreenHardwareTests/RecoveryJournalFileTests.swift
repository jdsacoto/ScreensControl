import XCTest
import Darwin
import ScreenCore
@testable import ScreenHardware

/// Only temporary files and pure state are exercised; no display APIs are called.
final class RecoveryJournalFileTests: XCTestCase {
    private let identity = "2E78B693-1056-4A6A-9168-0412B5D2156F"

    func testPassiveInitializationCreatesNoJournalOrDirectory() throws {
        try withTemporaryDirectory { root in
            let child = root.appendingPathComponent("not-created", isDirectory: true)
            let file = try RecoveryJournalFile(url: child.appendingPathComponent("recovery.json"))
            let state = RecoveryJournalManager(enabled: true, file: file)
            XCTAssertNil(state.pending)
            XCTAssertTrue(state.canMutate)
            XCTAssertFalse(FileManager.default.fileExists(atPath: child.path))
        }
    }

    func testFirstOriginalIsPrivateAndNotOverwrittenByLaterChanges() throws {
        try withTemporaryDirectory { root in
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let state = RecoveryJournalManager(enabled: true, file: file)
            XCTAssertTrue(state.recordBrightness(identity: identity, kind: .apple, value: 0.7))
            XCTAssertTrue(state.recordBrightness(identity: identity, kind: .apple, value: 0.1))
            let saved = try file.load()
            XCTAssertEqual(saved?.displays.first?.brightness?.value, 0.7)
            let attributes = try FileManager.default.attributesOfItem(atPath: file.url.path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
            let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
            XCTAssertEqual(Set(files), Set(["recovery.json"]))
        }
    }

    func testPreviousSessionBlocksNewChangesAndDoesNotMixOriginals() throws {
        try withTemporaryDirectory { root in
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let first = RecoveryJournalManager(enabled: true, file: file)
            XCTAssertTrue(first.recordGamma(identity: identity))
            let bytes = try Data(contentsOf: file.url)
            let next = RecoveryJournalManager(enabled: true, file: file)
            XCTAssertEqual(next.pending?.displayCount, 1)
            XCTAssertEqual(next.pending?.gammaPending, true)
            XCTAssertFalse(next.canMutate)
            XCTAssertFalse(next.recordBrightness(identity: identity, kind: .apple, value: 0.8))
            let unchanged = try Data(contentsOf: file.url)
            XCTAssertEqual(unchanged, bytes)
        }
    }

    func testPartialRestorationRetainsUnfinishedComponents() throws {
        try withTemporaryDirectory { root in
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let first = RecoveryJournalManager(enabled: true, file: file)
            XCTAssertTrue(first.recordGamma(identity: identity))
            XCTAssertTrue(first.recordBrightness(identity: identity, kind: .apple, value: 0.7))
            XCTAssertTrue(first.finishCurrent(identity: identity, component: .gamma))
            let partial = try file.load()
            XCTAssertEqual(partial?.displays.first?.gammaModified, false)
            XCTAssertEqual(partial?.displays.first?.brightness?.value, 0.7)
            XCTAssertTrue(first.finishCurrent(identity: identity, component: .brightness))
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
        }
    }

    func testPendingPartialProgressPreservesInputUntilExplicitDiscard() throws {
        try withTemporaryDirectory { root in
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let first = RecoveryJournalManager(enabled: true, file: file)
            XCTAssertTrue(first.recordGamma(identity: identity))
            XCTAssertTrue(first.recordVCP(identity: identity, code: 0x60, value: 17, maximum: 18))
            let next = RecoveryJournalManager(enabled: true, file: file)
            guard var partial = next.previous else { XCTAssertTrue(false); return }
            partial.displays[0].gammaModified = false
            XCTAssertTrue(next.replacePrevious(partial))
            XCTAssertEqual(next.pending?.hasDisruptiveChanges, true)
            XCTAssertFalse(next.canMutate)
            XCTAssertTrue(next.discardPending())
            XCTAssertNil(next.pending)
            XCTAssertTrue(next.canMutate)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("recovery-discarded-v1.json").path))
        }
    }

    func testCorruptJournalBlocksMutationsAndExplicitDiscardQuarantinesIt() throws {
        try withTemporaryDirectory { root in
            let url = root.appendingPathComponent("recovery.json")
            let corrupt = Data("{not valid JSON".utf8)
            try writePrivate(corrupt, to: url)
            let state = RecoveryJournalManager(enabled: true, file: try RecoveryJournalFile(url: url))
            XCTAssertFalse(state.canMutate)
            XCTAssertTrue(state.pending?.errorMessage != nil)
            XCTAssertFalse(state.recordGamma(identity: identity))
            XCTAssertTrue(state.discardPending())
            let quarantine = root.appendingPathComponent("recovery-discarded-v1.json")
            let saved = try Data(contentsOf: quarantine)
            let attributes = try FileManager.default.attributesOfItem(atPath: quarantine.path)
            XCTAssertEqual(saved, corrupt)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
            XCTAssertTrue(state.canMutate)
        }
    }

    func testUnsafePermissionsAreRejectedAndExplicitDiscardNarrowsThem() throws {
        try withTemporaryDirectory { root in
            let url = root.appendingPathComponent("recovery.json")
            try writePrivate(Data("bad".utf8), to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            let file = try RecoveryJournalFile(url: url)
            XCTAssertTrue(rejects { _ = try file.load() })
            try file.quarantine()
            let attributes = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("recovery-discarded-v1.json").path)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
    }

    func testSymlinkLeafCannotBeReadReplacedOrChmoddedThroughDiscard() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("untouched.json")
            let bytes = Data("untouched".utf8)
            try writePrivate(bytes, to: target)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
            let link = root.appendingPathComponent("recovery.json")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
            let file = try RecoveryJournalFile(url: link)
            XCTAssertTrue(rejects { _ = try file.load() })
            XCTAssertTrue(rejects { try file.save(document()) })
            XCTAssertTrue(rejects { try file.quarantine() })
            let unchanged = try Data(contentsOf: target)
            let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
            XCTAssertEqual(unchanged, bytes)
            XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o644)
        }
    }

    func testDirectorySymlinkAndHardLinkAreRejected() throws {
        try withTemporaryDirectory { root in
            let actual = root.appendingPathComponent("actual", isDirectory: true)
            try FileManager.default.createDirectory(at: actual, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
            let link = root.appendingPathComponent("alias", isDirectory: true)
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: actual)
            let throughLink = try RecoveryJournalFile(url: link.appendingPathComponent("recovery.json"))
            XCTAssertTrue(rejects { _ = try throughLink.load() })
            XCTAssertTrue(rejects { try throughLink.save(document()) })
            let original = root.appendingPathComponent("original.json")
            try writePrivate(document().encoded(), to: original)
            let duplicate = root.appendingPathComponent("recovery.json")
            try FileManager.default.linkItem(at: original, to: duplicate)
            let file = try RecoveryJournalFile(url: duplicate)
            XCTAssertTrue(rejects { _ = try file.load() })
            XCTAssertTrue(rejects { try file.quarantine() })
        }
    }

    func testOversizedJournalIsNotLoadedOrExpandedIntoQuarantine() throws {
        try withTemporaryDirectory { root in
            let url = root.appendingPathComponent("recovery.json")
            try writePrivate(Data(repeating: 0x41, count: RecoveryJournalDocument.maximumBytes + 1), to: url)
            let file = try RecoveryJournalFile(url: url)
            XCTAssertTrue(rejects { _ = try file.load() })
            XCTAssertTrue(rejects { try file.quarantine() })
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("recovery-discarded-v1.json").path))
        }
    }

    func testTwoFreshInstancesCannotOverwriteEachOthersSession() throws {
        try withTemporaryDirectory { root in
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let first = RecoveryJournalManager(enabled: true, file: file)
            let second = RecoveryJournalManager(enabled: true, file: file)
            XCTAssertTrue(first.recordGamma(identity: identity))
            let original = try Data(contentsOf: file.url)
            XCTAssertFalse(second.recordBrightness(identity: identity, kind: .apple, value: 0.5))
            let unchanged = try Data(contentsOf: file.url)
            XCTAssertEqual(unchanged, original)
            XCTAssertFalse(second.canMutate)
        }
    }

    func testDirectoryLockContentionFailsClosedWithoutOverwriting() throws {
        try withTemporaryDirectory { root in
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let descriptor = open(root.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
            XCTAssertTrue(descriptor >= 0)
            guard descriptor >= 0 else { return }
            defer { _ = flock(descriptor, LOCK_UN); close(descriptor) }
            XCTAssertEqual(flock(descriptor, LOCK_EX | LOCK_NB), 0)
            XCTAssertTrue(rejects { try file.save(document()) })
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
        }
    }

    func testInterruptedAtomicWriteLeavesOnlyOneReusableBoundedStage() throws {
        try withTemporaryDirectory { root in
            let temporary = root.appendingPathComponent(".recovery-write-v1.tmp")
            try writePrivate(Data("unfinished".utf8), to: temporary)
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let expected = document()
            try file.save(expected)
            let actual = try file.load()
            let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
            XCTAssertEqual(actual, expected)
            XCTAssertEqual(Set(files), Set(["recovery.json"]))
        }
    }

    func testAtomicWriteRefusesAnUnsafeStagingSymlink() throws {
        try withTemporaryDirectory { root in
            let target = root.appendingPathComponent("untouched.json")
            let bytes = Data("untouched".utf8)
            try writePrivate(bytes, to: target)
            try FileManager.default.createSymbolicLink(at: root.appendingPathComponent(".recovery-write-v1.tmp"), withDestinationURL: target)
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            XCTAssertTrue(rejects { try file.save(document()) })
            let unchanged = try Data(contentsOf: target)
            XCTAssertEqual(unchanged, bytes)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.url.path))
        }
    }

    func testDisabledPersistenceNeverTouchesAnExistingJournal() throws {
        try withTemporaryDirectory { root in
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let bytes = Data("existing".utf8)
            try writePrivate(bytes, to: file.url)
            let demo = RecoveryJournalManager(enabled: false, file: file)
            XCTAssertNil(demo.pending)
            XCTAssertTrue(demo.recordGamma(identity: identity))
            XCTAssertTrue(demo.discardPending())
            let unchanged = try Data(contentsOf: file.url)
            XCTAssertEqual(unchanged, bytes)
        }
    }

    func testJournalLocationsRejectNetworkQueryFragmentAndTraversal() {
        for text in ["https://example.com/recovery.json", "file://remote/tmp/recovery.json", "file:///tmp/recovery.json?write=1", "file:///tmp/recovery.json#other", "file:///tmp/../recovery.json"] {
            let url = URL(string: text)!
            XCTAssertTrue(rejects { _ = try RecoveryJournalFile(url: url) })
        }
    }

    func testVisibilityOverrideCannotReintroduceDarkCurrentBaselineOnDiskFailure() throws {
        try withTemporaryDirectory { root in
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let state = RecoveryJournalManager(enabled: true, file: file)
            XCTAssertTrue(state.recordBrightness(identity: identity, kind: .apple, value: 0))
            // Replace the path with a symlink to force durable acknowledgement to
            // fail. The existing original remains untouched at its new path.
            let original = root.appendingPathComponent("held-original.json")
            try FileManager.default.moveItem(at: file.url, to: original)
            try FileManager.default.createSymbolicLink(at: file.url, withDestinationURL: original)
            XCTAssertFalse(state.finishVisibilityOverride(identity: identity, component: .brightness))
            XCTAssertTrue(state.current.displays.isEmpty)
            let retained = try RecoveryJournalDocument.decode(Data(contentsOf: original))
            XCTAssertEqual(retained.displays.first?.brightness?.value, 0)
            XCTAssertTrue(state.pending?.errorMessage != nil)
        }
    }

    func testCurrentSessionRescueDropsDarkBaselineButRetainsOtherUnfinishedComponents() throws {
        try withTemporaryDirectory { root in
            let file = try RecoveryJournalFile(url: root.appendingPathComponent("recovery.json"))
            let state = RecoveryJournalManager(enabled: true, file: file)
            XCTAssertTrue(state.recordBrightness(identity: identity, kind: .apple, value: 0))
            XCTAssertTrue(state.recordVCP(identity: identity, code: 0x62, value: 20, maximum: 100))
            let original = root.appendingPathComponent("held-original.json")
            try FileManager.default.moveItem(at: file.url, to: original)
            try FileManager.default.createSymbolicLink(at: file.url, withDestinationURL: original)
            XCTAssertFalse(state.finishCurrent(identity: identity, component: .vcp(0x62)))
            XCTAssertNil(state.previous)
            XCTAssertTrue(state.pending?.errorMessage != nil)
            // This is the no-previous/current-error branch of explicit rescue:
            // after verified visible brightness, acknowledge despite disk failure.
            XCTAssertEqual(RecoveryVisibilityPolicy.brightness(0), 0.5)
            XCTAssertFalse(state.finishVisibilityOverride(identity: identity, component: .brightness))
            XCTAssertNil(state.current.displays.first?.brightness)
            XCTAssertEqual(state.current.displays.first?.vcps.first?.code, 0x62)
            let retained = try RecoveryJournalDocument.decode(Data(contentsOf: original))
            XCTAssertEqual(retained.displays.first?.brightness?.value, 0)
            XCTAssertEqual(retained.displays.first?.vcps.first?.code, 0x62)
        }
    }

    private func document() -> RecoveryJournalDocument {
        RecoveryJournalDocument(displays: [RecoveryDisplaySnapshot(identity: UUID(uuidString: identity)!, gammaModified: true)])
    }

    private func writePrivate(_ data: Data, to url: URL) throws {
        try data.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        var resolved = [CChar](repeating: 0, count: Int(PATH_MAX))
        guard realpath(FileManager.default.temporaryDirectory.path, &resolved) != nil else { throw RecoveryJournalError.invalidLocation }
        let root = URL(fileURLWithPath: String(cString: resolved), isDirectory: true)
            .appendingPathComponent("screenscontrol-journal-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: root) }
        try body(root)
    }

    private func rejects(_ action: () throws -> Void) -> Bool {
        do { try action(); return false } catch { return true }
    }
}
