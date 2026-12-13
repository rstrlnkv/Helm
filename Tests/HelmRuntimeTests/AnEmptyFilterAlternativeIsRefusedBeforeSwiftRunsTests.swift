import HelmTestSupport
import XCTest

/// `Scripts/test.sh` promises that a `--filter` alternative it cannot count is
/// named and failed (`Scripts/test.sh`, its header). An empty alternative
/// cannot be counted at all: `swift test` reads it as a pattern matching every
/// test, so a trailing `|` turns a family run into the whole suite, and the
/// runner's count never fails it.
///
/// What is run: the real script, with a stub `swift` first on `PATH` that
/// records its arguments and exits 0, so a failure here is a recorded call,
/// never a suite spent. The test goes on only if the spawned shell resolves
/// `swift` to the stub.
///
/// What is asserted: an empty alternative is refused before `swift` runs (the
/// stub never called, status 1, the runner's `==> FAIL (runner exit=1, swift
/// test exit=not run)` as the last stdout line, and stderr naming the empty
/// alternative), since a bare exit would pass an empty script. The controls: a
/// value with no empty alternative reaches `swift` with exactly its arguments.
///
/// Why a group counts: `(A|)` has no empty piece when the value is split
/// on `|` — it falls into `(A` and `)` — yet its regular expression has an
/// empty alternative and, by the regex, matches everything, while
/// `Foo(A|B)Tests` has none.
final class AnEmptyFilterAlternativeIsRefusedBeforeSwiftRunsTests: XCTestCase {

    private static let a = "EveryPointerArrivesTests"
    private static let b = "AStartedToolCannotKillTheAppTests"

    private struct Outcome {
        let status: Int32
        let stdout: String
        let stderr: String
        /// Every call the stub recorded, each as the arguments it received.
        let calls: [[String]]
    }

    private var stubDirectory: URL!
    private var record: URL!
    private var workDirectory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        let root = scratchDirectory("filter-stub")
        stubDirectory = root.appendingPathComponent("bin")
        workDirectory = root.appendingPathComponent("work")
        record = root.appendingPathComponent("record")
        try FileManager.default.createDirectory(at: stubDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
        let stub = stubDirectory.appendingPathComponent("swift")
        try """
            #!/bin/bash
            { echo CALL; printf '<%s>\\n' "$@"; } >> "$STUB_RECORD"
            if [ -f "$STUB_RECORD.output" ]; then cat "$STUB_RECORD.output"; fi
            exit 0
            """.write(to: stub, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stub.path)
    }

    private var environment: [String: String] {
        [
            "PATH": "\(stubDirectory.path):/usr/bin:/bin",
            "HOME": workDirectory.path,
            "TMPDIR": workDirectory.path + "/",
            "STUB_RECORD": record.path,
            "HELM_TEST_LOG": workDirectory.appendingPathComponent("log").path,
        ]
    }

    private func launch(_ arguments: [String], program: String = "/bin/bash") throws -> (Int32, String, String) {
        let out = workDirectory.appendingPathComponent("stdout")
        let err = workDirectory.appendingPathComponent("stderr")
        FileManager.default.createFile(atPath: out.path, contents: nil)
        FileManager.default.createFile(atPath: err.path, contents: nil)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: program)
        task.arguments = arguments
        task.environment = environment
        task.currentDirectoryURL = workDirectory
        task.standardInput = FileHandle.nullDevice
        let outHandle = try FileHandle(forWritingTo: out)
        let errHandle = try FileHandle(forWritingTo: err)
        task.standardOutput = outHandle
        task.standardError = errHandle
        try task.run()
        task.waitUntilExit()
        try? outHandle.close()
        try? errHandle.close()
        return (task.terminationStatus,
                (try? String(contentsOf: out, encoding: .utf8)) ?? "",
                (try? String(contentsOf: err, encoding: .utf8)) ?? "")
    }

    /// The runner, run for real with the stub on `PATH`.
    private func runner(_ arguments: [String]) throws -> Outcome {
        try? FileManager.default.removeItem(at: record)
        try? FileManager.default.removeItem(at: workDirectory.appendingPathComponent("log"))
        let script = RepoSource.root.appendingPathComponent("Scripts/test.sh").path
        let (status, stdout, stderr) = try launch([script] + arguments)
        let recorded = (try? String(contentsOf: record, encoding: .utf8)) ?? ""
        var calls: [[String]] = []
        for line in recorded.components(separatedBy: "\n") where !line.isEmpty {
            if line == "CALL" { calls.append([]) }
            else if line.hasPrefix("<"), line.hasSuffix(">"), !calls.isEmpty {
                calls[calls.count - 1].append(String(line.dropFirst().dropLast()))
            }
        }
        return Outcome(status: status, stdout: stdout, stderr: stderr, calls: calls)
    }

    /// Nothing below may run unless a spawned shell finds the stub; the other
    /// answer is the real `swift test` over the whole suite.
    private func requireTheStubToBeWhatRunsAsSwift() throws {
        let (status, stdout, _) = try launch(["-c", "command -v swift"])
        let resolved = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let expected = stubDirectory.appendingPathComponent("swift").path
        guard status == 0,
              URL(fileURLWithPath: resolved).resolvingSymlinksInPath().path
                  == URL(fileURLWithPath: expected).resolvingSymlinksInPath().path else {
            XCTFail("a spawned shell resolves swift to «\(resolved)», not the stub; nothing is run")
            throw XCTSkip("the stub is not first on PATH")
        }
    }

    // MARK: - What is refused

    private static let emptyAlternatives = ["", "\(a)|", "|\(a)", "\(a)||\(b)", "(\(a)|)", "(|\(a))"]

    /// Each value spelled as `--filter X` and as `--filter=X`.
    private static var refusedRows: [[String]] {
        var rows: [[String]] = []
        for value in emptyAlternatives {
            rows.append(["--filter", value])
            rows.append(["--filter=\(value)"])
        }
        rows.append(["--filter"])
        rows.append(["--filter", a, "--filter", ""])
        rows.append(["--filter=\(a)", "--filter="])
        rows.append(["--filter", a, "--filter="])
        rows.append(["--filter=\(a)", "--filter", ""])
        rows.append(["--filter", "", "--filter", a])
        rows.append(["--filter=", "--filter=\(a)"])
        return rows
    }

    func testAnEmptyAlternativeIsRefusedBeforeSwiftRuns() throws {
        try requireTheStubToBeWhatRunsAsSwift()
        XCTAssertGreaterThan(Self.refusedRows.count, 15, "the table of rows has shrunk")

        for row in Self.refusedRows {
            let spelled = row.map { "«\($0)»" }.joined(separator: " ")
            let outcome = try runner(row)
            let lastLine = outcome.stdout.components(separatedBy: "\n").last { !$0.isEmpty } ?? ""

            XCTAssertTrue(outcome.calls.isEmpty, """
                \(spelled): swift was started \(outcome.calls.count) time(s) with \
                \(outcome.calls.first ?? []) — an empty alternative reached the run
                """)
            XCTAssertEqual(outcome.status, 1, "\(spelled): the runner exited \(outcome.status), not 1")
            XCTAssertTrue(lastLine.hasPrefix("==> FAIL (runner exit=1, swift test exit=not run)"), """
                \(spelled): the last line is «\(lastLine)», not the runner's refusal before swift test runs
                """)
            let said = outcome.stderr.lowercased()
            XCTAssertTrue(said.contains("--filter") && said.contains("empty"), """
                \(spelled): standard error does not say the --filter alternative is empty: «\(outcome.stderr)»
                """)
        }
    }

    // MARK: - What still goes through

    private static let reachingRows: [[String]] = [
        ["--filter", a], ["--filter=\(a)"],
        ["--filter", "\(a)|\(b)"], ["--filter=\(a)|\(b)"],
        ["--filter", "Foo(\(a)|\(b))Tests"], ["--filter=Foo(\(a)|\(b))Tests"],
        ["--filter", "Foo(A|B)Tests"], ["--filter=Foo(A|B)Tests"],
    ]

    func testAnAlternativeThatIsNotEmptyStillReachesSwift() throws {
        try requireTheStubToBeWhatRunsAsSwift()

        for row in Self.reachingRows {
            let spelled = row.map { "«\($0)»" }.joined(separator: " ")
            let outcome = try runner(row)
            XCTAssertEqual(outcome.calls.count, 1, """
                \(spelled): swift was started \(outcome.calls.count) time(s); stderr: «\(outcome.stderr)»
                """)
            XCTAssertEqual(outcome.calls.first,
                           ["test", "--explicit-target-dependency-import-check", "error"] + row,
                           "\(spelled): swift did not receive the arguments it was given")
        }
    }

    func testOnlyCompletedCasesCanEarnAPassingVerdict() throws {
        try requireTheStubToBeWhatRunsAsSwift()
        let run = "Test Case '-[Example.FooTests testOne]' "
        let start = run + "started.\n"
        let passed = start + run + "passed (0.001 seconds).\n"
        let skipped = start + run + "skipped (0.001 seconds).\n"
        let second = passed.replacingOccurrences(of: "testOne", with: "testTwo")
        let cases: [(String, [String], String, String)] = [
            ("", [], "FAIL", "unknown"),
            ("Build complete!\n", [], "FAIL", "0"),
            (start, [], "FAIL", "0"),
            (start + run + "failed (0.001 seconds).\n", [], "FAIL", "0"),
            (passed + run + "passed (0.001 seconds).\n", [], "FAIL", "0"),
            (start + second, [], "FAIL", "0"),
            (skipped, ["--filter", "FooTests"], "SKIPPED", "1"),
            (skipped + second, [], "PASS", "1"),
            (passed, ["--filter", "FooTests"], "PASS", "0"),
            (passed, ["--filter", "ooTests"], "FAIL", "0"),
            (passed, ["--filter", ".*ooTests"], "PASS", "0"),
            (skipped + "Executed 2 tests, with 1 test skipped and 1 failure (0 unexpected)\n", [], "FAIL", "1"),
            ("[1/1] Testing Example.FooTests/testOne\n", ["--parallel"], "PASS", "unknown")
        ]
        let output = URL(fileURLWithPath: record.path + ".output")
        for (log, args, verdict, count) in cases {
            try log.write(to: output, atomically: true, encoding: .utf8)
            let result = try runner(args)
            let last = try XCTUnwrap(result.stdout.split(separator: "\n").last)
            XCTAssertEqual(result.calls.count, 1)
            XCTAssertEqual(result.status, verdict == "PASS" ? 0 : 1, "\(log) \(last)")
            XCTAssertTrue(last.hasPrefix("==> \(verdict) ("), "\(log) \(last)")
            XCTAssertTrue(last.contains(" skipped=\(count) "), "\(log) \(last)")
        }
    }
}
