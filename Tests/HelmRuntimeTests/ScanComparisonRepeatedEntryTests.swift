import XCTest
@testable import HelmRuntime

/// One repeated entry, on each side in turn.
///
/// A repeated entry is counted once on either side: `went` is read from a
/// set, and `appeared` and `stayed` must be too.
final class ScanComparisonRepeatedEntryTests: XCTestCase {

    func testBackgroundNoticeCountsOnlyTheGrowthOfEachPathOnce() {
        let before = [item("/growing", 100), item("/shrinking", 150), item("/gone", 80)]
        let after = [item("/growing", 130), item("/shrinking", 120), item("/new", 40)]
        let change = ScanComparison.between(previous: before, current: after + [item("/growing", 110)])
        XCTAssertEqual(ScanNews.finding(in: change, floor: 70), .init(count: 2, bytes: 70))
        XCTAssertNil(ScanNews.finding(in: change, floor: 71))
        XCTAssertNil(ScanNews.finding(in: ScanComparison.between(previous: nil, current: after), floor: 1))
    }

    func testLargeFolderDoesNotTriggerANoticeWhenItShrinksOrGrowsByOneByte() {
        let old = 2_000_000_000
        for size in [old - 1, old, old + 1] {
            let change = ScanComparison.between(previous: [item("/folder", old)],
                                                current: [item("/folder", size)])
            XCTAssertNil(ScanNews.finding(in: change))
        }
    }

    func testAnUntrustedJournalCannotOverflowTheNotificationTotal() {
        let change = ScanComparison.between(previous: [item("/one", .min)],
                                            current: [item("/one", .max), item("/two", 1)])
        XCTAssertEqual(ScanNews.finding(in: change), .init(count: 2, bytes: .max))
    }

    /// The mirror of the existing `testARepeatedPathDoesNotBreakTheComparison`,
    /// which puts the repeat on the previous side only.
    func testARepeatedEntryInTheCurrentListAppearsOnce() {
        let change = ScanComparison.between(previous: [],
                                            current: [item("/a", 10), item("/a", 10)])
        XCTAssertEqual(change.appeared.map(\.path), ["/a"],
                       "one file was reported as two arrivals")
        XCTAssertEqual(ScanNews.finding(in: change, floor: 1)?.bytes, 10,
                       "the bytes of one file were counted twice")
    }

    /// The same on the unchanged side, which is what a page's "still there"
    /// figure is drawn from.
    func testARepeatedEntryThatStayedIsCountedOnce() {
        let change = ScanComparison.between(previous: [item("/a", 10)],
                                            current: [item("/a", 10), item("/a", 10)])
        XCTAssertEqual(change.stayed.map(\.path), ["/a"])
        XCTAssertEqual(change.stayed.map(\.bytes), [10])
    }
}
