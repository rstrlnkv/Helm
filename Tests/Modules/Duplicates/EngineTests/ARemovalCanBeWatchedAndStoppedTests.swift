import Foundation
import HelmRuntime
import HelmTestSupport
import XCTest
@testable import Module_Duplicates_Engine

/// The heaviest read in the module obeys Stop between files.
///
/// `trash` verifies every pair before anything moves — minutes on an
/// external drive. The verification port here parks on purpose: a check that answers
/// on the spot is over before Stop can be pressed, so every assertion about
/// "while it runs" would pass with the guard deleted.
final class ARemovalCanBeWatchedAndStoppedTests: XCTestCase {

    // Under the home, because `UserFileScope` refuses everything else and
    // the scope gate runs before the verification.
    private lazy var directory = scratchDirectory("watched-removal")

    @discardableResult
    private func write(_ name: String, _ contents: String) throws -> String {
        try writeText(name, contents, in: directory)
    }

    private func plans(_ count: Int) throws -> [DuplicatePlan] {
        let keep = try write("keep.bin", "the same bytes")
        return try (0..<count).map {
            DuplicatePlan(remove: try write("copy\($0).bin", "the same bytes"), keep: keep)
        }
    }

    private func stopRemoval(of engine: DuplicatesEngine) {
        engine.stopRemoval()
    }

    func testReplacingTheVerifiedCopyBeforeTheMoveDoesNotTrashTheNewFile() async throws {
        let plans = try plans(1)
        let copy = URL(fileURLWithPath: plans[0].remove)
        let saved = directory.appendingPathComponent("verified-file")
        let ticks = Ticks()
        let engine = DuplicatesEngine(settings: suiteSealGuard(),
                                      trashing: { _ in XCTFail("the replacement reached the Trash") })
        let result = await engine.trash(plans) { tick in
            ticks.add(tick)
            guard case .moving = tick else { return }
            do {
                try FileManager.default.moveItem(at: copy, to: saved)
                try Data("new content".utf8).write(to: copy)
            } catch { XCTFail("could not replace the fixture: \(error)") }
        }
        XCTAssertEqual(ticks.seen, ["verified", "moving"])
        XCTAssertEqual(try Data(contentsOf: saved), Data("the same bytes".utf8))
        XCTAssertEqual(try Data(contentsOf: copy), Data("new content".utf8))
        XCTAssertEqual(result.refused.map(\.reason), [.changedSinceScan])
        XCTAssertTrue(result.removed.isEmpty)
        XCTAssertEqual(result.freedBytes, 0)
    }

    func testStopBetweenFilesIsANamedOutcomeAndNothingMoves() async throws {
        let parked = ParkedVerify()
        let recorder = TrashRecorder()
        let engine = DuplicatesEngine(settings: suiteSealGuard(),
                                      trashing: { recorder.add($0) },
                                      verifying: { { parked.check($0, $1) } })
        let plans = try plans(3)

        let removal = Task { await engine.trash(plans) }
        // The subject first: the verification really began.
        await waitUntilReached("parked.calls >= 1", within: .seconds(5)) { parked.calls >= 1 }
        XCTAssertEqual(parked.calls, 1, "the removal never reached its first pair")

        stopRemoval(of: engine)
        // Every pair could go through from here — so a loop that ignores the
        // stop finishes all three instead of hanging, and the count below
        // catches it.
        parked.release(3)
        let result = await removal.value

        XCTAssertTrue(result.cancelled, "a stopped removal did not say so")
        XCTAssertEqual(result.removed, [])
        XCTAssertEqual(recorder.count, 0, "Stop was pressed and files moved anyway")
        XCTAssertEqual(parked.calls, 1,
                       "the loop went on verifying after the person said stop")
    }

    /// What was already known when Stop landed is still reported: a refusal is
    /// never silently discarded, stopped or not.
    func testAStoppedReplyKeepsTheRefusalsItAlreadyKnew() async throws {
        let parked = ParkedVerify()
        let engine = DuplicatesEngine(settings: suiteSealGuard(),
                                      trashing: neverTrashes,
                                      verifying: { { parked.check($0, $1) } })
        var plans = try plans(2)
        plans.append(DuplicatePlan(remove: "/System/Library/nope.bin",
                                   keep: plans[0].keep))

        let removal = Task { await engine.trash(plans) }
        await waitUntilReached("parked.calls >= 1", within: .seconds(5)) { parked.calls >= 1 }
        XCTAssertEqual(parked.calls, 1)

        stopRemoval(of: engine)
        parked.release(2)
        let result = await removal.value

        XCTAssertTrue(result.cancelled)
        XCTAssertEqual(result.refused.map(\.reason), [.outOfScope])
        XCTAssertEqual(result.refused.map(\.path), ["/System/Library/nope.bin"])
    }

    /// Stop with no removal running is a no-op, not a crash and not a stop
    /// stored up for the next press.
    func testStopWithNothingRunningStopsNothingLater() async throws {
        let engine = DuplicatesEngine(settings: suiteSealGuard(), trashing: { try FileManager.default.removeItem(at: $0) })
        stopRemoval(of: engine)

        let plans = try plans(1)
        let result = await engine.trash(plans)

        XCTAssertFalse(result.cancelled,
                       "a stop pressed before the removal cancelled the removal after it")
        XCTAssertEqual(result.removed.count, 1)
    }

    /// `.moving` says the Trash has the batch: after the last `.verified`, once,
    /// and never on a stopped removal.
    private final class Ticks: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [String] = []
        func add(_ tick: RemovalTick) {
            lock.withLock {
                switch tick {
                case .verified: all.append("verified")
                case .moving: all.append("moving")
                }
            }
        }
        var seen: [String] { lock.withLock { all } }
    }

    func testMovingArrivesOnceAfterTheLastPairAndNeverOnAStop() async throws {
        let ran = Ticks()
        let ranEngine = DuplicatesEngine(settings: suiteSealGuard(),
                                         trashing: { try FileManager.default.removeItem(at: $0) })
        _ = await ranEngine.trash(try plans(2), progress: { ran.add($0) })
        XCTAssertEqual(ran.seen, ["verified", "verified", "moving"])

        let parked = ParkedVerify()
        let stopped = Ticks()
        let engine = DuplicatesEngine(settings: suiteSealGuard(), trashing: neverTrashes,
                                      verifying: { { parked.check($0, $1) } })
        let plans = try plans(3)
        let removal = Task { await engine.trash(plans, progress: { stopped.add($0) }) }
        await waitUntilReached("parked.calls >= 1", within: .seconds(5)) { parked.calls >= 1 }
        stopRemoval(of: engine)
        parked.release(3)
        _ = await removal.value
        XCTAssertFalse(stopped.seen.contains("moving"), "a stopped removal said the Trash had the batch")
    }
}
