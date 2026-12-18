import Foundation

/// A host monitor commits this entire file atomically after checking the original
/// ZIP at install time and independently observing each subsequent head. Only the
/// monitor can advance or replace the durable history. Never use a release body,
/// defaults or a file in the user's home as a substitute for this journal.
package struct InstalledReleaseHistory: Codable {
    typealias Reader = InstalledReleaseStatus

    struct Observation: Codable {
        let lines: [String]
        let head: Reader.Reading
        let checkedAt: Int
    }

    let schema: Int
    let path: String
    let volume: String
    let bundleFileID: UInt64
    let receipt: Reader.Receipt
    let observations: [Observation]

    /// Replay the durable observations in order. A historical offer inside a
    /// batch is not evidence that the monitor saw that offer as the live head.
    private final class Replay: Reader.Journal {
        private var value: Reader.Checkpoint?
        func load(for candidate: String) throws -> Reader.Checkpoint? { value }
        func replace(for candidate: String, expected: Reader.Checkpoint?, with checkpoint: Reader.Checkpoint) throws {
            guard value == expected else { throw Reader.Refusal.persistence }
            value = checkpoint
        }
    }

    func phase(at location: String, volumeID: String, fileID: UInt64,
               installation: Reader.Installation, now: Int) throws -> Reader.Phase {
        guard schema == 1, path == location, volume == volumeID, bundleFileID == fileID,
              !observations.isEmpty else { throw Reader.Refusal.installation }
        let reader = Reader(receipt: receipt, journal: Replay()) { installation }
        var previous = 0
        for observation in observations {
            guard observation.checkedAt >= previous, observation.checkedAt <= now,
                  observation.head.readAt > 0 else { throw Reader.Refusal.freshness }
            _ = try reader.reconcile(observation.lines, head: observation.head, now: observation.checkedAt)
            previous = observation.checkedAt
        }
        return try reader.offline()
    }

    private static func hasNoACL(_ fd: Int32) -> Bool {
        guard let acl = acl_get_fd(fd) else { return errno == ENOENT }
        acl_free(UnsafeMutableRawPointer(acl))
        return false
    }

    package static func protectedData(at path: String) -> Data? {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW_ANY)
        guard fd >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == 0, info.st_nlink == 1, hasNoACL(fd),
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o022 == 0,
              info.st_size > 0, info.st_size <= PropertyListFile.byteCeiling,
              let data = try? file.read(upToCount: PropertyListFile.byteCeiling + 1),
              data.count == info.st_size else { return nil }
        return data
    }
}

extension AppBuild {
    /// Called off the main thread. The Journal is external to the sealed bundle.
    package static func confirmedStable() -> Bool {
        let path = Bundle.main.bundleURL.path
        func volumeID() -> String? {
            try? URL(fileURLWithPath: path).resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString
        }
        var bundle = stat()
        var after = stat()
        guard packagedChannel == "RC", takesPublishedBuilds,
              lstat(path, &bundle) == 0, bundle.st_mode & S_IFMT == S_IFDIR,
              let volume = volumeID(), let installation = InstalledReleaseStatus.Installation.current()
        else { return false }
        let historyPath = InstalledReleaseHistory.file(volume: volume, fileID: bundle.st_ino, hash: installation.appHash)
        guard let data = InstalledReleaseHistory.protectedData(at: historyPath),
              let history = try? JSONDecoder().decode(InstalledReleaseHistory.self, from: data),
              lstat(path, &after) == 0, after.st_ino == bundle.st_ino, after.st_dev == bundle.st_dev,
              volumeID() == volume,
              PropertyListFile.infoPlist(ofBundleAt: Bundle.main.bundleURL)?["HelmChannel"] as? String == "RC",
              InstalledReleaseHistory.protectedData(at: historyPath) == data else { return false }
        return (try? history.phase(at: path, volumeID: volume, fileID: bundle.st_ino, installation: installation,
                                   now: Int(Date().timeIntervalSince1970))) == .stable
    }
}
