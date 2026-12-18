import Foundation
import HelmRuntime

/// A one-shot host utility, never executed by Helm. Inputs come from distinct
/// trusted host jobs. No caller-supplied paths, publisher override or clock.
enum MonitorError: Error { case unauthorized, unreadable, conflict, failedWrite }

typealias History = InstalledReleaseHistory

func required(_ path: String) throws -> Data {
    guard let data = History.protectedData(at: path) else { throw MonitorError.unreadable }
    return data
}

func current(_ file: String) throws -> Data? {
    var info = stat()
    if lstat(file, &info) == 0 { return try required(file) }
    guard errno == ENOENT else { throw MonitorError.unreadable }
    return nil
}

func update() throws {
    guard geteuid() == 0, CommandLine.arguments.count == 1 else { throw MonitorError.unauthorized }
    let lock = open("/private/var/db/com.helm.app.release-history.lock", O_RDWR | O_CREAT | O_NOFOLLOW_ANY | O_NONBLOCK, 0o600)
    guard lock >= 0 else { throw MonitorError.conflict }
    defer { close(lock) }
    guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw MonitorError.conflict }
    let prefix = "/private/var/db/com.helm.app.release-"
    let binding = try required(prefix + "install.json")
    let file = try History.file(for: binding)
    let before = try current(file)
    let anchorPath = "/private/etc/helm-release-observer.pub"
    let anchor = try required(anchorPath)
    let witness = try required(prefix + "head.json")
    let signature = try required(prefix + "head.sig")
    let decisions = try required(prefix + "decisions.json")
    let now = Int(Date().timeIntervalSince1970)
    let next = try History.advance(previous: before, binding: binding, witness: witness,
                                   signature: signature, anchor: anchor, decisions: decisions, now: now)
    guard try current(file) == before, try required(prefix + "install.json") == binding,
          try required(anchorPath) == anchor, try required(prefix + "head.sig") == signature,
          try required(prefix + "head.json") == witness,
          try required(prefix + "decisions.json") == decisions else { throw MonitorError.conflict }
    if before == next { return }
    let temporary = file + "." + UUID().uuidString
    let fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY, 0o644)
    guard fd >= 0 else { throw MonitorError.failedWrite }
    defer { unlink(temporary) }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    try handle.write(contentsOf: next)
    try handle.synchronize()
    try handle.close()
    var info = stat()
    guard try required(temporary) == next, lstat(temporary, &info) == 0, info.st_mode & 0o004 != 0,
          rename(temporary, file) == 0 else { throw MonitorError.failedWrite }
}

do {
    try update()
} catch {
    FileHandle.standardError.write(Data("Release history refused.\n".utf8))
    exit(1)
}
