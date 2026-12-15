import XCTest
@testable import Module_Layout_UI

final class FortnightSummaryTests: XCTestCase {
    func testTwoFullDaysStillGiveVoiceOverBothFigures() {
        let days = Array(repeating: 0, count: 12) + [Int.max, Int.max]
        let summary = LyStr.fortnightSummary(days: days, language: .en)
        XCTAssertEqual(summary.components(separatedBy: "9,223,372,036,854,775,807").count, 3)
    }

    func testTheTotalAndTodayStayDistinct() {
        let summary = LyStr.fortnightSummary(days: [4, 3], language: .en)
        XCTAssertTrue(summary.contains("7"))
        XCTAssertTrue(summary.contains("3"))
    }
}
