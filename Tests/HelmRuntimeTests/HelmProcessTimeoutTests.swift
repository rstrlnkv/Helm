import XCTest
import HelmTestSupport
@testable import HelmRuntime

/// `HelmProcess.run` blocks until the tool closes its output — which for a tool
/// that has hung (a brew waiting on another brew's lock, an installer waiting
/// for input nobody can give) is never. The caller's thread is parked for the
/// life of the process, and everything behind it queues. A deadline turns that
/// into an answer: a named status, promptly.
final class HelmProcessTimeoutTests: XCTestCase {

    func testOutputLargerThanThePipeIsDrainedBeforeWaiting() {
        let run = HelmProcess.runData("/bin/dd", ["if=/dev/zero", "bs=65536", "count=6"], timeout: 4)
        XCTAssertEqual(run.status, 0)
        XCTAssertEqual(run.output, Data(repeating: 0, count: 6 * 65536))
    }

    func testAnExpiredRequestDoesNotStartWriting() {
        let file = scratchDirectory("process-expired").appendingPathComponent("started")
        let run = HelmProcess.run("/usr/bin/touch", [file.path], timeout: 0)
        XCTAssertEqual(run.status, HelmProcess.timedOutStatus)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testClosingOutputDoesNotCancelTheDeadline() {
        let run = HelmProcess.run("/bin/sh", ["-c", "exec 1>&-; sleep 2"], timeout: 0.2)
        XCTAssertEqual(run.status, HelmProcess.timedOutStatus)
        XCTAssertEqual(run.output, "")
    }

    func testMalformedBytesKeepTheRestOfTheOutputAndExitStatus() {
        let run = HelmProcess.run("/bin/sh", ["-c", "printf 'abc\\377def'; exit 7"], timeout: 3)
        XCTAssertEqual(run.status, 7)
        XCTAssertEqual(run.output, "abc\u{FFFD}def")
    }

    func testChildWithAnInheritedPipeCannotKeepWorkingAfterTimeout() async throws {
        try await checkWorker(closingOutput: false)
    }

    func testClosingItsOwnOutputDoesNotExemptAWorkerFromTimeout() async throws {
        try await checkWorker(closingOutput: true)
    }

    private func checkWorker(closingOutput: Bool) async throws {
        let folder = scratchDirectory("process-descendant")
        let ready = folder.appendingPathComponent("ready").path
        let late = folder.appendingPathComponent("late").path
        let close = closingOutput ? "exec 1>&-;" : ""
        let command = #"(trap '' TERM; \#(close) echo yes > "$1"; sleep 3; echo late > "$2") & wait"#
        let began = ContinuousClock.now
        let result = HelmProcess.run("/bin/sh", ["-c", command, "test", ready, late], timeout: 0.3)
        XCTAssertEqual(result.status, HelmProcess.timedOutStatus)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ready))
        try await Task.sleep(until: began.advanced(by: .milliseconds(3800)), clock: .continuous)
        XCTAssertFalse(FileManager.default.fileExists(atPath: late))
    }

    /// The failure being looked for is a hang; it must be reported, not waited
    /// on. `/bin/sleep` writes nothing and exits in 30 s — far past the suite's
    /// patience, well within the machine's.
    func testAHungToolIsCutOffAtTheDeadline() {
        let started = Date()
        let result = HelmProcess.run("/bin/sleep", ["30"], timeout: 0.3)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(result.status, HelmProcess.timedOutStatus,
                       "a tool that never answered came back as something other than a timeout")
        XCTAssertLessThan(elapsed, 10,
                          "the deadline passed at 0.3 s and run returned only after \(elapsed) s")
    }

    /// The deadline is not delivered by abandoning the child: it is terminated.
    /// The shell traps TERM and leaves a marker, which is the only way to see
    /// from outside that the signal arrived. (`sleep` runs in the background and
    /// `wait` is interruptible, so the trap fires at the signal rather than
    /// after the sleep.)
    func testTheChildIsTerminatedNotAbandoned() async {
        let dir = scratchDirectory("process-timeout")
        let marker = dir.appendingPathComponent("terminated")
        let script = "trap 'echo gone > \"\(marker.path)\"; exit 0' TERM; sleep 30 & wait"
        _ = HelmProcess.run("/bin/sh", ["-c", script], timeout: 0.3)
        // The trap needs a moment to write after the signal lands.
        await waitUntilReached("the trap wrote its marker") { FileManager.default.fileExists(atPath: marker.path) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path),
                      "the deadline passed and the child was left running")
    }

    /// A tool that answers in time is untouched: same status, same output as
    /// the deadline-free path.
    func testAToolThatAnswersInTimeIsUntouched() {
        let result = HelmProcess.run("/bin/sh", ["-c", "printf hi; exit 3"], timeout: 5)
        XCTAssertEqual(result.status, 3)
        XCTAssertEqual(result.output, "hi")
    }

    /// `.merged` carries both streams in write order, and keeps the deadline.
    func testMergedStandardErrorIsReadAndStillBounded() {
        let both = HelmProcess.runData("/bin/sh", ["-c", "echo out; echo err >&2"],
                                       timeout: 5, standardError: .merged)
        XCTAssertEqual(String(decoding: both.output, as: UTF8.self), "out\nerr\n")
        let plain = HelmProcess.runData("/bin/sh", ["-c", "echo out; echo err >&2"], timeout: 5)
        XCTAssertEqual(String(decoding: plain.output, as: UTF8.self), "out\n")
        let hung = HelmProcess.runData("/bin/sleep", ["30"], timeout: 0.3, standardError: .merged)
        XCTAssertEqual(hung.status, HelmProcess.timedOutStatus)
    }
}
