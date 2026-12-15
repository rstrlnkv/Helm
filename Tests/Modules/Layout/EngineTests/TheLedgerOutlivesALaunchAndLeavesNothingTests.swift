import HelmTestSupport
import XCTest
@testable import Module_Layout_Engine

/// The second half of where the count lives: what it leaves behind. The first,
/// that it outlives a launch, is `TheLedgerCountsAcrossALaunchTests` below.
///
/// It leaves nothing behind when nobody asked for a file. Keyed to the process
/// id, every test would share one ledger; keyed per instance, every run would
/// leave directories in `$TMPDIR`.
final class TheLedgerOutlivesALaunchAndLeavesNothingTests: XCTestCase {

    /// Nobody named a directory, so nothing is written. Outside the app the
    /// count is kept in memory and dies with the process — which is what makes
    /// a suite of these leave the disk exactly as it found it.
    func testWithNoDirectoryNamedNothingReachesTheDisk() {
        // Only the ledger's own file is looked at, by modification date and size:
        // `$TMPDIR` is shared, another program's file there is not this store's
        // doing, and a stale copy of the ledger's file must not hide a rewrite.
        let folders = [LedgerStore.defaultHome.path, NSTemporaryDirectory()]
        let before = folders.map { ledgerFile(in: $0) }
        let store = LedgerStore()
        store.record(characters: 8, on: Date())
        XCTAssertEqual(store.totals(now: Date()).today.words, 1,
                       "the count still has to work — in memory is not «switched off»")

        for (folder, was) in zip(folders, before) {
            XCTAssertEqual(ledgerFile(in: folder), was,
                       "a ledger nobody asked to persist wrote its file into \(folder)")
        }
    }

    /// And two of them do not share it, whatever else they share.
    func testTwoStoresWithNoDirectoryDoNotCountForEachOther() {
        let one = LedgerStore()
        let other = LedgerStore()
        one.record(characters: 5, on: Date())
        XCTAssertEqual(one.totals(now: Date()).today.words, 1)
        XCTAssertEqual(other.totals(now: Date()).today.words, 0,
                       "one store's count reached another — the suite would read its neighbours' words")
    }

    private func ledgerFile(in folder: String) -> String? {
        let path = (folder as NSString).appendingPathComponent(LedgerStore.fileName)
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return "\(attributes[.modificationDate] ?? "")/\(attributes[.size] ?? "")"
    }
}

/// It outlives a launch — that is the whole reason the file exists.
final class TheLedgerCountsAcrossALaunchTests: XCTestCase {

    func testStoredCountersCannotOverflowOnReadOrOnTheNextConversion() throws {
        let directory = scratchDirectory("ledger-limits")
        let now = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let yesterday = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -1, to: now))
        let stamp = ConversionLedger.stamp(of: now, calendar: .current)
        let full = ["stamp": stamp, "words": Int.max, "characters": Int.max]
        let invalid = ["stamp": stamp - 1, "words": Int.min, "characters": -1]
        let data = try JSONSerialization.data(withJSONObject: ["days": [full, full, invalid]])
        try data.write(to: directory.appendingPathComponent(LedgerStore.fileName))

        let store = LedgerStore(directory: directory)
        let limit = LedgerFigures(words: .max, characters: .max)
        let before = store.totals(now: now)
        XCTAssertEqual(before.today, limit)
        XCTAssertEqual(before.allTime, limit)
        XCTAssertEqual(before.recent.last, Int.max)
        XCTAssertEqual(before.recent.dropLast().last, 0)
        store.record(characters: 1, on: now)
        XCTAssertEqual(store.totals(now: now).today, limit)
        // A saturated value alone would look unchanged even if the save failed.
        store.record(words: 2, characters: 7, on: yesterday)
        XCTAssertEqual(store.totals(now: now).recent.dropLast().last, 2)
        let reopened = LedgerStore(directory: directory)
        XCTAssertEqual(reopened.totals(now: now).today, limit)
        XCTAssertEqual(reopened.totals(now: yesterday).today, LedgerFigures(words: 2, characters: 7))
    }

    func testACountWrittenByOneStoreIsReadByTheNext() {
        let directory = scratchDirectory("ledger-relaunch")
        let first = LedgerStore(directory: directory)
        first.record(characters: 6, on: Date())
        // The write is on the store's own queue; `totals` goes through the same
        // one, so asking is also waiting for it.
        XCTAssertEqual(first.totals(now: Date()).today.words, 1)

        // A second store over the same directory is the next launch.
        let second = LedgerStore(directory: directory)
        XCTAssertEqual(second.totals(now: Date()).today.words, 1,
                       "the count did not survive — this is the whole reason the file exists")
        XCTAssertEqual(second.totals(now: Date()).today.characters, 6)
    }

    /// A selection is several words, and the ledger has to hear that: counting
    /// a fixed sentence as one word understates the estimate by exactly the
    /// number of layout switches the person did not have to make.
    func testASentenceIsCountedAsItsWords() {
        let store = LedgerStore(directory: scratchDirectory("ledger-sentence"))
        store.record(words: 3, characters: 12, on: Date())
        let today = store.totals(now: Date()).today
        XCTAssertEqual(today.words, 3)
        XCTAssertEqual(today.characters, 12)
    }
}
