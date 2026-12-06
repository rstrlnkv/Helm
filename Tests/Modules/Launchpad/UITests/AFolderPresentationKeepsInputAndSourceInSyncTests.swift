import XCTest
@testable import Module_Launchpad_Engine
@testable import Module_Launchpad_UI

@MainActor final class AFolderPresentationKeepsInputAndSourceInSyncTests: XCTestCase {
    func testOpeningDoesNotAcceptTheInvisibleApps() throws {
        let id = UUID()
        let rig = makeRig(id)
        let state = rig.state
        state.open(folder: id)
        let ticket = try XCTUnwrap(state.pendingFolderReveal)
        let point = try XCTUnwrap(state.card).center(ofSlot: 0)
        XCTAssertEqual(LaunchpadHit.at(point, in: state.surface), .none)
        XCTAssertNil(state.menu(at: point))
        XCTAssertNil(state.menu(forTile: "b"))
        XCTAssertFalse(state.pointerDown(point, time: 1))
        state.beginRenaming(selectAll: false)
        XCTAssertFalse(state.renaming)
        state.move(dx: 1, dy: 0)
        XCTAssertNil(state.selection)
        state.selection = 0
        state.activate()
        state.openApp("b", "B")
        XCTAssertTrue(rig.launched.isEmpty)

        state.finishFolderReveal(ticket)
        XCTAssertNotNil(state.menu(at: point))
        XCTAssertNotNil(state.menu(forTile: "b"))
        XCTAssertNil(state.menu(forTile: "a"), "the background has no menu while the modal is up")
        state.openApp("a", "A")
        XCTAssertTrue(rig.launched.isEmpty, "a stale action from the background cannot launch")
        XCTAssertTrue(state.pointerDown(point, time: 2))
        state.pointerUp(point, time: 2.01)
        XCTAssertEqual(rig.launched, ["b"])
    }

    func testOpeningCapturesTheWellBeforeResettingThePageDrag() throws {
        let id = UUID()
        let rig = makeRig(id)
        let state = rig.state
        let base = try XCTUnwrap(state.folderSource(id)).rect
        let offset = -state.geometry.cellWidth
        let shifted = base.offsetBy(dx: offset, dy: 0)
        state.drag.offset = offset
        let tap = CGPoint(x: shifted.midX, y: shifted.midY)
        XCTAssertTrue(state.pointerDown(tap, time: 1))
        state.pointerUp(tap, time: 1.01)
        XCTAssertEqual(state.openFolder, id, "the translated well, not the tile in that unshifted cell, opens")
        let flight = try XCTUnwrap(state.folderFlight)
        XCTAssertEqual(state.drag.offset, 0)
        XCTAssertEqual(flight.source?.rect, shifted)
        state.finishFolderReveal(flight.ticket)
        state.closeFolder()
        guard case .back(let rect) = flight.exit else { return XCTFail("the settled well can take the return") }
        XCTAssertEqual(rect, base)
    }

    func testEscapeDuringOpeningReversesAndAnOldCompletionCannotUnlockTheNextVisit() throws {
        let id = UUID()
        let rig = makeRig(id)
        let state = rig.state
        state.open(folder: id)
        let first = try XCTUnwrap(state.folderFlight)
        first.progress = 0.3
        state.beginRenaming(selectAll: true, afterReveal: true)
        state.escape()
        XCTAssertNil(state.openFolder)
        XCTAssertEqual(rig.closes, 0)
        guard case .back(let rect) = first.exit else { return XCTFail("Escape must reverse to the unchanged well") }
        XCTAssertEqual(rect, first.source?.rect)
        state.open(folder: id)
        let next = try XCTUnwrap(state.pendingFolderReveal)
        state.finishFolderReveal(first.ticket)
        XCTAssertEqual(state.pendingFolderReveal, next)
        XCTAssertFalse(state.renaming)
        state.beginRenaming(selectAll: true, afterReveal: true)
        state.finishFolderReveal(next)
        XCTAssertTrue(state.renaming)
    }

    func testAChangingGridFadesInPlaceOnDismissal() throws {
        for change in ["search", "mode", "missing"] {
            let id = UUID()
            let rig = makeRig(id)
            let state = rig.state
            state.open(folder: id)
            let flight = try XCTUnwrap(state.folderFlight)
            flight.progress = 0.37
            switch change {
            case "search": state.search = "a"
            case "mode": state.setView(.categories)
            default:
                rig.catalog.reading = CatalogReading(apps: rig.catalog.reading.apps.filter { $0.id == "a" }, complete: true)
                state.update(snapshot: rig.engine.read(reason: .refresh))
            }
            XCTAssertNil(state.openFolder, change)
            guard case .fade(let frozen) = flight.exit else { return XCTFail("\(change) has no reliable return target") }
            XCTAssertEqual(frozen, 0.37, change)
        }
    }

    func testRegriddingDuringOpeningDoesNotRetargetAnInFlightWell() throws {
        let id = UUID()
        let rig = makeRig(id)
        let state = rig.state
        state.open(folder: id)
        let flight = try XCTUnwrap(state.folderFlight)
        flight.progress = 0.41
        var settings = LaunchpadGridSettings.standard
        settings.showNames = false
        state.regrid(settings)
        XCTAssertEqual(state.openFolder, id)
        XCTAssertNotEqual(state.folderSource(id)?.rect, flight.source?.rect)
        state.closeFolder()
        guard case .fade(let frozen) = flight.exit else { return XCTFail("the regrid moved the well during opening") }
        XCTAssertEqual(frozen, 0.41)
    }

    func testAnExistingLiftCanFinishInTheOpeningCardButEscapeStillCancelsTheLift() async throws {
        for cancel in [true, false] {
            let id = UUID()
            let rig = makeRig(id)
            let state = rig.state
            rig.lift(0)
            state.pointerMoved(rig.core(1), time: 1)
            state.tick(at: 1.31)
            state.tick(at: 1.71)
            XCTAssertEqual(state.openFolder, id)
            XCTAssertFalse(state.folderControlsReady)
            XCTAssertTrue(state.pointerBusy)
            let point = try XCTUnwrap(state.card).center(ofSlot: 0)
            XCTAssertEqual(LaunchpadHit.at(point, in: state.surface), .tile(address: 0, core: false))
            XCTAssertNil(state.menu(at: point))
            if cancel {
                state.escape()
                XCTAssertEqual(state.openFolder, id)
                XCTAssertFalse(state.pointerBusy)
                XCTAssertEqual(LaunchpadHit.at(point, in: state.surface), .none)
                XCTAssertTrue(rig.placed.isEmpty)
            } else {
                state.pointerMoved(point, time: 2)
                state.pointerUp(point, time: 2.1)
                XCTAssertFalse(state.pointerBusy)
                let placing = try XCTUnwrap(state.placing)
                await placing.value
                XCTAssertEqual(rig.placed.count, 1)
                XCTAssertTrue(state.folderApps.contains { $0.id == "a" })
            }
        }
    }

    func testAnOutgoingHoveredWellKeepsItsOwnHoldWhileAnotherFolderOpens() throws {
        let a = UUID(), b = UUID()
        let rig = makeOverlapRig(a, b)
        let state = rig.state
        state.recordFolderHover(0.4, folder: a, page: 0)
        state.open(folder: a)
        let first = try XCTUnwrap(state.folderFlight)
        state.finishFolderReveal(first.ticket)
        state.closeFolder()
        guard case .back(let rect) = first.exit else { return XCTFail("A must have a return well") }
        XCTAssertEqual(rect, first.source?.rect)
        XCTAssertEqual(state.claimFolderHoverReturns(state.folderHoverReturnTickets), [first.ticket])
        state.recordFolderHover(0, folder: a, page: 0)
        state.recordFolderHover(0.8, folder: b, page: 0)
        state.open(folder: b)
        let second = try XCTUnwrap(state.folderFlight)
        XCTAssertEqual(state.openFolder, b)
        XCTAssertEqual(state.folderHoverHeld(for: a), 0.4, "B must not shrink A before A's plate lands")
        XCTAssertEqual(state.folderHoverHeld(for: b), 0.8)
        state.finishFolderReveal(second.ticket)
        state.closeFolder()
        XCTAssertEqual(state.folderHoverHeld(for: a), 0.4)
        XCTAssertEqual(state.folderHoverReturnTickets, [first.ticket, second.ticket])
        XCTAssertEqual(state.claimFolderHoverReturns(state.folderHoverReturnTickets), [second.ticket], "B's closing transaction must not reattach A's completion")
        state.finishFolderHoverReturn(first.ticket)
        XCTAssertNil(state.folderHoverHeld(for: a))
        XCTAssertEqual(state.folderHoverHeld(for: b), 0.8, "A's completion must not release B")
        state.finishFolderHoverReturn(second.ticket)
        XCTAssertNil(state.folderHoverHeld(for: b))
    }

    func testAnOlderReturnCompletionCannotReleaseAReopenedFolder() throws {
        let a = UUID()
        let rig = makeOverlapRig(a, UUID())
        let state = rig.state
        state.recordFolderHover(0.4, folder: a, page: 0)
        state.open(folder: a)
        let first = try XCTUnwrap(state.folderFlight)
        first.progress = 0.3
        state.escape()
        state.recordFolderHover(0, folder: a, page: 0)
        state.open(folder: a)
        let reopened = try XCTUnwrap(state.folderFlight)
        XCTAssertNotEqual(reopened.ticket, first.ticket)
        XCTAssertEqual(reopened.source?.rect, first.source?.rect, "the interrupted return keeps the same hover endpoint")
        XCTAssertEqual(state.folderHoverHeld(for: a), 0.4)
        state.finishFolderReveal(reopened.ticket)
        state.closeFolder()
        state.finishFolderHoverReturn(first.ticket)
        XCTAssertEqual(state.folderHoverHeld(for: a), 0.4, "the older visit cannot end the newer return")
        state.finishFolderHoverReturn(reopened.ticket)
        XCTAssertNil(state.folderHoverHeld(for: a))
    }

    func testShutdownClearsOverlappingReturnsAndIgnoresLateCallbacks() throws {
        let a = UUID(), b = UUID()
        let rig = makeOverlapRig(a, b)
        let state = rig.state
        for folder in [a, b] {
            state.recordFolderHover(0.6, folder: folder, page: 0)
            state.open(folder: folder)
            state.finishFolderReveal(try XCTUnwrap(state.folderFlight).ticket)
            state.closeFolder()
        }
        let tickets = state.folderHoverReturnTickets
        XCTAssertEqual(tickets.count, 2)
        state.shutdown()
        XCTAssertTrue(state.folderHoverReturnTickets.isEmpty)
        XCTAssertNil(state.folderHoverHeld(for: a))
        XCTAssertNil(state.folderHoverHeld(for: b))
        for ticket in tickets { state.finishFolderHoverReturn(ticket) }
        state.recordFolderHover(1, folder: a, page: 0)
        state.setShown(true)
        let rest = try XCTUnwrap(state.folderSource(a)).rect
        state.open(folder: a)
        XCTAssertEqual(state.folderFlight?.source?.rect, rest, "a late paint sample must not repopulate the stopped state")
    }

    private func makeOverlapRig(_ a: UUID, _ b: UUID) -> LiftRig {
        LiftRig(self, apps: ["a", "b", "c", "d"], layout: LaunchpadLayout(items: [
            .folder(.init(id: a, name: "A", apps: ["a", "b"])),
            .folder(.init(id: b, name: "B", apps: ["c", "d"]))
        ]), waitsForFolderPresentation: true)
    }

    private func makeRig(_ id: UUID) -> LiftRig {
        LiftRig(self, apps: ["a", "b", "c"], layout: LaunchpadLayout(items: [
            .app("a"), .folder(.init(id: id, name: "F", apps: ["b", "c"]))
        ]), waitsForFolderPresentation: true)
    }
}
