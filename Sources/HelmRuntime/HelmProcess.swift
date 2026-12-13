import Darwin
import Foundation
import HelmLaunch

/// The one way Helm runs a command-line tool. Architecture/RunningOtherPrograms.md § Running other programs.
///
/// **Order.** Output is read to the end before the wait. A child whose output
/// exceeds the pipe buffer blocks on the write while a parent waiting first
/// blocks on the wait, and neither ever finishes.
///
/// **The wait itself.** `Process.waitUntilExit()` polls a run loop in 50 ms
/// steps, so every call pays tens of milliseconds whether or not the child has
/// finished. Reading to EOF already proves the child closed its output; the
/// termination handler supplies the status without the poll.
public enum HelmProcess {
    /// Where a tool's standard error goes. `discarded` for every parsed query;
    /// `merged` only for the one caller whose whole answer is a diagnostic
    /// (Homebrew's `brew doctor`).
    public enum StandardError: Sendable {
        case discarded
        case merged
    }

    public struct Result: Sendable {
        public let status: Int32
        public let output: String
        public init(status: Int32, output: String) {
            self.status = status
            self.output = output
        }
    }

    /// **How many tools `run` and `runData` will have out at once.**
    ///
    /// A repeatedly pressable control can start tools faster than they finish
    /// (a Homebrew search is several Ruby processes of seconds each), and enough
    /// of them at once crash the launch itself. A screen should not ask
    /// (`SharedLatestRequest`); this is the floor under every screen that goes
    /// through `run` or `runData`: a caller asking for more gets a queue rather
    /// than more processes. **`start` takes no slot**, so a tool launched
    /// through it (Homebrew's streamed runs, the updater's swap) is not counted
    /// and not held back.
    ///
    /// A ceiling on *concurrency*, not a guess at what the machine can take:
    /// these tools wait on a network or a disk, so the core count is not the
    /// useful number. Small, fixed, and far below what a page can exhaust.
    static let launchCeiling = 8

    /// The slots, and the count for a test to read.
    ///
    /// A semaphore rather than a queue of work: `runData` already blocks its own
    /// thread for the life of the child, so waiting for a slot is the same kind
    /// of wait. A thread holding a slot runs no caller code.
    private static let slots = DispatchSemaphore(value: launchCeiling)
    private static let live = LiveLaunches()

    /// The most tools that were out at once since the last reading. A test seam:
    /// a cap is a claim about what happens under load, and load is the only way
    /// to read it back.
    static func peakLaunchesForTesting() -> Int { live.peak() }

    /// The status of a run whose deadline passed before the tool answered.
    ///
    /// A named constant, because whoever reads it has to tell a timeout from a
    /// failure: "brew is hung" shown as "no packages installed" is a lie about
    /// the machine. Distinguishable from anything a child can produce: exit
    /// codes are 0…255, a signal death reports the signal number, and -1 means
    /// the spawn itself failed.
    public static let timedOutStatus: Int32 = -2

    /// The most arguments one launch takes, the executable path not counted.
    /// `NSTask` raises `NSInvalidArgumentException` ("too many arguments (N) --
    /// limit is 4096") past it, and `HelmLaunchTask` turns that into status -1.
    /// It is `NSTask`'s own count limit, not `ARG_MAX` bytes. Here because this
    /// type owns launching; a caller whose argv grows with the data cuts its
    /// list by it.
    public static let maxArguments = 4096

    /// A run with no `timeout` waits for the tool as long as it takes. With one,
    /// the queue, output and exit share one deadline. A late tool and its
    /// verified process group receive TERM and, after a two-second grace,
    /// KILL if still running. The result is
    /// `timedOutStatus` with no output. Without one, a hung `brew` waiting on
    /// another brew's lock parks the calling thread for the life of the process.
    @discardableResult
    public static func run(_ path: String,
                           _ arguments: [String],
                           env: [String: String]? = nil,
                           timeout: TimeInterval? = nil) -> Result {
        let r = runData(path, arguments, env: env, deadline: timeout)
        return Result(status: r.status, output: String(decoding: r.output, as: UTF8.self))
    }

    /// The bytes themselves, for a caller whose parser wants `Data`: a JSON
    /// decode routed through `run` pays for a String it never reads, and the
    /// round-trip holds both copies at the peak.
    ///
    /// `standardError: .merged` points stderr at the same pipe as stdout, in
    /// write order; the deadline, TERM, grace and KILL are the same.
    public static func runData(_ path: String,
                               _ arguments: [String],
                               env: [String: String]? = nil,
                               timeout: TimeInterval,
                               standardError: StandardError = .discarded) -> (status: Int32, output: Data) {
        runData(path, arguments, env: env, deadline: timeout, standardError: standardError)
    }

    /// Stderr is discarded unless the one merged caller asks: a tool's
    /// diagnostics are not its output, and every other caller parses what it gets.
    ///
    /// `nullDevice`, not a `Pipe()`. A pipe nobody reads holds about 64 KB
    /// and then blocks the child in `write(2)`, so it never closes stdout and
    /// the read below never returns: the read-before-wait deadlock on the other
    /// side. A `brew` warning per formula reaches 64 KB easily.
    private static func runData(_ path: String,
                                _ arguments: [String],
                                env: [String: String]?,
                                deadline: TimeInterval?,
                                standardError: StandardError = .discarded) -> (status: Int32, output: Data) {
        // Take a slot before opening a pipe. A request that expires in
        // the queue must never start the tool.
        if let deadline, !deadline.isFinite || deadline <= 0 { return (timedOutStatus, Data()) }
        let cutoff = deadline.map { seconds in
            seconds >= Double(Int.max) / 1e9 ? DispatchTime.distantFuture : .now() + seconds
        }
        guard slots.wait(timeout: cutoff ?? .distantFuture) == .success else {
            return (timedOutStatus, Data())
        }
        live.entered()
        var releaseOnReturn = true
        defer { if releaseOnReturn { releaseSlot() } }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if let env {
            var merged = ProcessInfo.processInfo.environment
            merged.merge(env) { _, new in new }
            process.environment = merged
        }

        let out = Pipe()
        process.standardOutput = out
        process.standardError = standardError == .merged ? out : FileHandle.nullDevice
        let finished = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finished.signal() }

        if let cutoff, DispatchTime.now() >= cutoff { return (timedOutStatus, Data()) }
        guard start(process, path: path) else { return (-1, Data()) }
        let reader = out.fileHandleForReading
        guard let cutoff else {
            let data = reader.readDataToEndOfFile()
            finished.wait()
            return (process.terminationStatus, data)
        }

        // Foundation starts a tool in its own group on macOS. Confirm this
        // while the leader is alive, before an inherited writer can outlive it.
        let pid = process.processIdentifier
        let ownsGroup = pid > 1 && pid != getpgrp() && getpgid(pid) == pid
        var output = Data()
        let closed = drain(reader, until: cutoff, into: &output)
        if closed, finished.wait(timeout: cutoff) == .success {
            return (process.terminationStatus, output)
        }

        func ownsLiveGroup() -> Bool {
            guard ownsGroup else { return false }
            // After reaping the leader, a new process with the same number
            // means the group we started has gone. A group can still exist
            // without a leader while one of its original children runs.
            let group = getpgid(pid)
            if group == -1 { return errno == ESRCH && killpg(pid, 0) == 0 }
            return group == pid && process.isRunning
        }

        func stop(_ signal: Int32) {
            guard ownsGroup else {
                if signal == SIGTERM, process.isRunning { process.terminate() }
                return
            }
            if ownsLiveGroup() { killpg(pid, signal) }
        }

        // Waiting for EOF and the leader is insufficient when a worker
        // closes its own stdout. Only a timed-out run with remaining group
        // members pays for this wait.
        func waitForWorkers(until limit: DispatchTime) {
            while DispatchTime.now() < limit, ownsLiveGroup() {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        stop(SIGTERM)
        let grace = DispatchTime.now() + 2
        let drained = closed || drain(reader, until: grace, into: &output, discard: true)
        var reaped = finished.wait(timeout: grace) == .success
        if drained && reaped { waitForWorkers(until: grace) }
        if !drained || !reaped || ownsLiveGroup() {
            stop(SIGKILL)
            let settle = DispatchTime.now() + .milliseconds(200)
            if !drained { _ = drain(reader, until: settle, into: &output, discard: true) }
            if !reaped { reaped = finished.wait(timeout: settle) == .success }
            if reaped { waitForWorkers(until: settle) }
        }
        if !reaped {
            // A delayed termination handler still owns the slot. Neither a
            // detached pipe writer nor its output can park a reader thread.
            releaseOnReturn = false
            DispatchQueue.global(qos: .utility).async {
                finished.wait()
                releaseSlot()
            }
        }
        return (timedOutStatus, Data())
    }

    private static func releaseSlot() {
        live.left()
        slots.signal()
    }

    /// The caller is the only reader. A readable pipe returns whatever is
    /// available, even when it is less than one buffer. Waiting with poll
    /// lets us stop reading if a detached descendant keeps a writer open.
    private static func drain(_ reader: FileHandle, until cutoff: DispatchTime,
                              into output: inout Data, discard: Bool = false) -> Bool {
        var pipe = pollfd(fd: reader.fileDescriptor, events: Int16(POLLIN), revents: 0)
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let now = DispatchTime.now().uptimeNanoseconds
            guard now < cutoff.uptimeNanoseconds else { return false }
            let remaining = cutoff.uptimeNanoseconds - now
            let millis = Int32(clamping: (remaining - 1) / 1_000_000 + 1)
            let ready = poll(&pipe, 1, millis)
            if ready == 0 || (ready < 0 && errno == EINTR) { continue }
            guard ready > 0, pipe.revents & Int16(POLLIN | POLLHUP) != 0 else { return false }
            let count = buffer.withUnsafeMutableBytes { Darwin.read(pipe.fd, $0.baseAddress, $0.count) }
            if count == 0 { return true }
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return false }
            if !discard { output.append(buffer, count: count) }
        }
    }

    /// **Starting the child, through the one door that cannot kill the app.**
    ///
    /// `try process.run()` cannot guard every refusal: `NSTask` raises an
    /// Objective-C exception on some launch paths, which goes past a Swift
    /// `catch` into `std::terminate`. `HelmLaunch.h` says which paths raise.
    ///
    /// The refusal is **logged rather than swallowed**: a launch Helm's own
    /// arguments were refused for is a defect in Helm, and the log is the only
    /// place it shows. The path is redacted; the exception's name is a
    /// Foundation constant.
    ///
    /// Public for a caller whose child outlives the call (the updater's swap
    /// script, Homebrew's streaming port), which cannot use `run` or `runData`.
    /// False rather than a throw, because the refusal is already logged and the
    /// caller that owns the process owns what to do about it.
    public static func start(_ process: Process, path: String) -> Bool {
        var failure: NSError?
        if HelmLaunchTask(process, &failure) { return true }
        let name = failure?.userInfo[HelmLaunchExceptionNameKey] as? String
        HelmLog.shared.warn("process", "could not start \(Redact.path(path))"
            + (name.map { ": raised \($0)" } ?? ""))
        return false
    }

    /// How many runs are in flight, and the most there have ever been at once.
    ///
    /// Its own locked object rather than two `static var`s, because it is
    /// touched from every thread that runs a tool.
    private final class LiveLaunches: @unchecked Sendable {
        private let lock = NSLock()
        private var now = 0
        private var most = 0

        func entered() {
            lock.lock(); now += 1; most = max(most, now); lock.unlock()
        }
        func left() { lock.lock(); now -= 1; lock.unlock() }
        /// Reads the peak **and clears it**, so one test's load cannot be read
        /// back by the next one as its own.
        func peak() -> Int {
            lock.lock(); defer { most = 0; lock.unlock() }; return most
        }
    }

}
