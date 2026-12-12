import XCTest
@testable import Module_Launchpad_Engine
@testable import Module_Launchpad_UI

@MainActor final class ADockInsetSurvivesRegridTests: XCTestCase {
    func testBottomDockReservesRoomInAppsAndCategoriesAfterRegrid() {
        let frame = CGRect(x: -1280, y: -900, width: 1280, height: 800)
        let visible = CGRect(x: -1280, y: -820, width: 1280, height: 695)
        let menuOnly = CGRect(x: -1280, y: -900, width: 1280, height: 775)
        let bottom = LaunchpadWindow.bottomSafe(frame: frame, visible: visible)
        let zero = LaunchpadWindow.bottomSafe(frame: frame, visible: menuOnly)
        XCTAssertEqual(bottom, 80)
        XCTAssertEqual(zero, 0)
        let bare = make(frame.size, bottom: zero)
        let docked = make(frame.size, bottom: bottom)
        var grid = LaunchpadGridSettings.standard
        grid.showNames = false
        grid.sizeMultiplier = 1.25

        for view in [LaunchpadViewMode.apps, .categories] {
            for state in [bare, docked] {
                state.setView(view)
                state.regrid(grid)
            }
            let a = bare.geometry, b = docked.geometry
            XCTAssertEqual(docked.categoriesShown, view == .categories)
            XCTAssertEqual(a.names, view == .categories)
            XCTAssertEqual(b.names, view == .categories)
            XCTAssertEqual(a.size, frame.size)
            XCTAssertEqual(b.size, frame.size, "the backdrop keeps the full display")
            XCTAssertEqual(b.bottomSafe, bottom, "regrid and pairing keep the Dock reservation")
            XCTAssertGreaterThan(b.dotsBottom, a.dotsBottom)
            XCTAssertGreaterThanOrEqual(b.dotsBottom, bottom)
            XCTAssertLessThanOrEqual(b.gridTop + b.pageHeight, b.size.height - b.dotsBottom - b.dotHit)
            XCTAssertLessThan(b.gridTop + b.pageHeight, a.gridTop + a.pageHeight)
            let oldEdge = CGPoint(x: 0, y: a.gridTop + a.pageHeight - 1)
            XCTAssertEqual(LaunchpadHit.at(oldEdge, in: bare.surface), .edge(-1))
            XCTAssertEqual(LaunchpadHit.at(oldEdge, in: docked.surface), .none, "the paging edge stops with the grid")

            let aCard = LaunchpadSurface.Card(geometry: a, count: 40)
            let bCard = LaunchpadSurface.Card(geometry: b, count: 40)
            XCTAssertTrue(bCard.paged)
            XCTAssertEqual(bCard.rect.midY, (b.size.height - bottom) / 2, accuracy: 0.0001)
            XCTAssertLessThan(bCard.rect.midY, aCard.rect.midY)
            XCTAssertLessThanOrEqual(bCard.rect.maxY, b.size.height - bottom)
            let hitSurface = LaunchpadSurface(geometry: b, page: 0, slots: [[]], card: bCard)
            XCTAssertEqual(LaunchpadHit.at(bCard.center(ofSlot: 0), in: hitSurface), .tile(address: 0, core: false))
        }
    }

    private func make(_ size: CGSize, bottom: CGFloat) -> LaunchpadScreenState {
        let rig = LiftRig(self, apps: ["a", "b"], screen: size)
        let state = LaunchpadScreenState(geometry: .make(for: size, topSafe: 25, bottomSafe: bottom))
        state.update(snapshot: rig.engine.read(reason: .refresh))
        return state
    }
}
