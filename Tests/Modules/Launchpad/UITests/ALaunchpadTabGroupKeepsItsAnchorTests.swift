import XCTest
@testable import Module_Launchpad_UI

@MainActor final class ALaunchpadTabGroupKeepsItsAnchorTests: XCTestCase {
    func testCategoryTabsKeepTheAppsGridAnchor() {
        checkAnchor(showNames: true)
    }

    func testCategoryTabsKeepTheUnnamedAppsGridAnchor() {
        checkAnchor(showNames: false)
    }

    func testNarrowScreenWithNoAppNamesKeepsRoomBesideSearch() {
        let state = LiftRig(self, apps: ["a", "b"], screen: CGSize(width: 1024, height: 768)).state
        let compact = LaunchpadGridSettings(automatic: false, rows: 2, columns: 3, iconSize: 56, showNames: false)
        state.regrid(compact)
        let apps = state.geometry
        XCTAssertTrue(apps.switchFits)
        XCTAssertLessThan(apps.sideInset, apps.gridLeft, "the narrow Apps grid no longer displaces the strip into search")
        state.setView(.categories)
        XCTAssertTrue(state.categoriesShown)
        XCTAssertTrue(state.geometry.switchFits)
        XCTAssertEqual(state.geometry.sideInset, apps.sideInset)
    }

    private func checkAnchor(showNames: Bool, file: StaticString = #filePath, line: UInt = #line) {
        let state = LiftRig(self, apps: ["a", "b"]).state
        var settings = LaunchpadGridSettings.standard
        settings.showNames = showNames
        state.regrid(settings)

        let apps = state.geometry
        let anchor = apps.gridLeft
        XCTAssertFalse(state.categoriesShown, file: file, line: line)
        XCTAssertEqual(apps.columns, 7, file: file, line: line)
        XCTAssertEqual(apps.names, showNames, file: file, line: line)
        XCTAssertTrue(apps.switchFits, file: file, line: line)
        XCTAssertEqual(apps.sideInset, anchor, "Apps tab group starts at the unpaired Apps grid edge", file: file, line: line)

        state.setView(.categories)
        let categories = state.geometry
        XCTAssertTrue(state.categoriesShown, file: file, line: line)
        XCTAssertEqual(categories.columns, 6, file: file, line: line)
        XCTAssertNotEqual(categories.gridLeft, anchor, "the paired grid edge is not the tab anchor", file: file, line: line)
        XCTAssertTrue(categories.switchFits, file: file, line: line)
        XCTAssertEqual(categories.sideInset, anchor, "Categories tab group keeps the unpaired Apps grid edge", file: file, line: line)

        state.setView(.apps)
        XCTAssertFalse(state.categoriesShown, file: file, line: line)
        XCTAssertEqual(state.geometry.sideInset, anchor, "returning to Apps keeps the tab group anchor", file: file, line: line)
    }
}
