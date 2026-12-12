import HelmUI
import XCTest
@testable import Module_Launchpad_Engine
@testable import Module_Launchpad_UI

@MainActor final class AFolderMorphFollowsTheVisibleWellTests: XCTestCase {
    func testOpeningStartsAtTheWellNotAtTheCenterOfTheCell() throws {
        let id = UUID()
        let layout = LaunchpadLayout(items: [.app("a"), .pageBreak, .app("b"), .folder(.init(id: id, name: "F", apps: ["c", "d"]))])
        let r = LiftRig(self, apps: ["a", "b", "c", "d"], layout: layout)
        XCTAssertNil(r.state.folderSource(id), "an off-page tile is not a visible source")
        r.state.go(to: 1)
        r.state.open(folder: id)
        XCTAssertEqual(r.state.openFolder, id)
        let slot = try XCTUnwrap(r.state.slots[1].last)
        let cell = r.g.frame(of: slot)
        let well = r.g.icon * LaunchpadMetrics.wellShare
        let source = try XCTUnwrap(r.state.folderSource(id)).rect
        XCTAssertEqual(source.midX, cell.midX, accuracy: 0.0001)
        XCTAssertEqual(source.midY, r.g.gridTop + cell.minY + r.g.iconTop + r.g.icon / 2, accuracy: 0.0001,
                       "the mark starts above the label chrome, not in the middle of the cell")
        XCTAssertEqual(source.width, well, accuracy: 0.0001)
        XCTAssertEqual(source.height, well, accuracy: 0.0001)
        let card = try XCTUnwrap(r.state.surface.card).rect
        let morph = LaunchpadFolderMorph(source: source, card: card, reduceMotion: false)
        let tile = morph.frame(at: 0), half = morph.frame(at: 0.5), open = morph.frame(at: 1)
        XCTAssertEqual(tile.rect, source)
        XCTAssertEqual(tile.radius, well * LaunchpadMetrics.wellCorner, accuracy: 0.0001)
        XCTAssertEqual(half.rect.minX, (source.minX + card.minX) / 2, accuracy: 0.0001)
        XCTAssertEqual(half.rect.minY, (source.minY + card.minY) / 2, accuracy: 0.0001)
        XCTAssertEqual(half.rect.width, (source.width + card.width) / 2, accuracy: 0.0001)
        XCTAssertEqual(half.rect.height, (source.height + card.height) / 2, accuracy: 0.0001)
        XCTAssertEqual(half.radius, (tile.radius + HelmRadius.panel) / 2, accuracy: 0.0001)
        XCTAssertEqual(open.rect, card)
        XCTAssertEqual(open.radius, HelmRadius.panel)
        XCTAssertEqual(morph.frame(at: 1.1).rect, card, "a spring's overshoot must not change the settled silhouette")
        XCTAssertEqual(morph.frame(at: -0.1).rect, source)
        r.state.closeFolder()
        XCTAssertNil(r.state.openFolder)
        XCTAssertEqual(r.state.folderSource(id)?.rect, tile.rect, "the reverse path hands back to the same well")
    }

    func testPointerOpeningCapturesAnInFlightHoverAndReversesToIt() throws {
        let id = UUID()
        let layout = LaunchpadLayout(items: [.folder(.init(id: id, name: "F", apps: ["a", "b"]))])
        let r = LiftRig(self, apps: ["a", "b"], layout: layout, waitsForFolderPresentation: true)
        let state = r.state
        let rest = try XCTUnwrap(state.folderSource(id)).rect
        r.countChanges()
        state.recordFolderHover(0.4, folder: id, page: 0)
        XCTAssertEqual(r.changes, 0, "sampling an animated frame must not invalidate the screen")
        let point = CGPoint(x: rest.midX, y: rest.midY)
        XCTAssertTrue(state.pointerDown(point, time: 1))
        state.pointerUp(point, time: 1.05)

        let flight = try XCTUnwrap(state.folderFlight)
        let lifted = try XCTUnwrap(flight.source).rect
        XCTAssertEqual(lifted.width, rest.width * 1.024, accuracy: 0.0001)
        XCTAssertEqual(lifted.midX, rest.midX, accuracy: 0.0001)
        XCTAssertEqual(lifted.midY, rest.midY, accuracy: 0.0001)
        XCTAssertEqual(state.folderHoverHeld(for: id), 0.4)
        // Hover can leave while the grid is hidden, but a reversal must still reach the handoff well.
        state.recordFolderHover(0, folder: id, page: 0)
        flight.progress = 0.3
        state.escape()
        guard case .back(let returned)? = flight.exit else { return XCTFail("the same well must reverse, not fade") }
        XCTAssertEqual(returned, lifted)
        XCTAssertEqual(state.folderHoverHeld(for: id), 0.4)
        state.finishFolderHoverReturn(UUID())
        XCTAssertEqual(state.folderHoverHeld(for: id), 0.4, "an obsolete completion cannot release this well")
        state.finishFolderHoverReturn(flight.ticket)
        XCTAssertNil(state.folderHoverHeld(for: id))
    }

    func testReturnOpensTheChosenFolderAtItsOwnWellNotTheHoveredWell() throws {
        let first = UUID(), second = UUID()
        let layout = LaunchpadLayout(items: [.folder(.init(id: first, name: "F", apps: ["a", "b"])),
                                               .folder(.init(id: second, name: "G", apps: ["c", "d"]))])
        let r = LiftRig(self, apps: ["a", "b", "c", "d"], layout: layout)
        let rest = try XCTUnwrap(r.state.folderSource(second)).rect
        r.state.recordFolderHover(1, folder: first, page: 0)
        r.state.selection = 1
        r.state.activate()
        XCTAssertEqual(r.state.openFolder, second)
        XCTAssertEqual(r.state.folderFlight?.source?.rect, rest)
        XCTAssertNil(r.state.folderHoverHeld(for: second))
    }

    func testHoverLiftNeedsAnEligibleHoveredTileAndMotion() {
        XCTAssertEqual(LaunchpadHoverLift.target(hovered: true, available: true, reduceMotion: false), 1)
        XCTAssertEqual(LaunchpadHoverLift.target(hovered: false, available: true, reduceMotion: false), 0)
        XCTAssertEqual(LaunchpadHoverLift.target(hovered: true, available: false, reduceMotion: false), 0)
        XCTAssertEqual(LaunchpadHoverLift.target(hovered: true, available: true, reduceMotion: true), 0)
    }

    func testLaunchAndEditPreventHover() {
        let r = LiftRig(self, apps: ["a", "b"])
        XCTAssertTrue(r.state.hoverLiftAvailable)
        r.state.editing = true
        XCTAssertFalse(r.state.hoverLiftAvailable)
        r.state.editing = false
        r.state.launched("a")
        XCTAssertFalse(r.state.hoverLiftAvailable)

    }

    func testReturnOpensAnAlreadyHoveredCategoryAndCloseUsesTheSameWell() throws {
        let r = LiftRig(self, apps: ["a", "b"])
        let state = r.state
        state.setView(.categories)
        let category = try XCTUnwrap(state.pages[state.page].first)
        let id = try XCTUnwrap(UUID(uuidString: category.id))
        XCTAssertNotEqual(id, LaunchpadHiddenBlock.id)
        let rest = try XCTUnwrap(state.folderSource(id)).rect
        state.recordFolderHover(1, folder: id, page: state.page)
        state.selection = 0
        state.activate()
        XCTAssertEqual(state.openFolder, id)
        let flight = try XCTUnwrap(state.folderFlight)
        let source = try XCTUnwrap(flight.source)
        XCTAssertEqual(source.rect.width, rest.width * 1.06, accuracy: 0.0001)
        let lifted = source.rect
        state.closeFolder()
        guard case .back(let returned)? = flight.exit else { return XCTFail("the category must return to the lifted well") }
        XCTAssertEqual(returned, lifted)
    }

    func testHiddenMorphDoesNotCaptureHoverAfterUnlock() async throws {
        let r = HiddenRig(.immediate(.success))
        let id = LaunchpadHiddenBlock.id
        r.chooseHiddenTile()
        let rest = try XCTUnwrap(r.state.folderSource(id)).rect
        r.state.recordFolderHover(1, folder: id, page: r.state.page)
        r.state.activate()
        await r.gate.settled()
        XCTAssertEqual(r.state.openFolder, id)
        XCTAssertEqual(r.state.folderFlight?.source?.rect, rest)
        XCTAssertNil(r.state.folderHoverHeld(for: id))
    }

    func testSmallProgressTransfersTheWellBeforeRevealingTheCardContents() {
        let morph = LaunchpadFolderMorph(source: CGRect(x: 13, y: 29, width: 52, height: 52),
                                        card: CGRect(x: 40, y: 70, width: 600, height: 300), reduceMotion: false)
        XCTAssertTrue(LaunchpadFolderMorph.tileOwnsWell(at: 0))
        XCTAssertEqual(morph.frame(at: 0).plateOpacity, 0)
        let early = morph.frame(at: 0.1)
        XCTAssertFalse(LaunchpadFolderMorph.tileOwnsWell(at: 0.1))
        XCTAssertEqual(early.plateOpacity, 1)
        XCTAssertEqual(early.preview, 1)
        XCTAssertEqual(early.contents, 0)
        let half = morph.frame(at: 0.5)
        XCTAssertGreaterThan(half.preview, 0)
        XCTAssertLessThan(half.preview, 1)
        XCTAssertGreaterThan(half.contents, 0)
        XCTAssertLessThan(half.contents, 1)
        XCTAssertEqual(morph.frame(at: 1).preview, 0)
        XCTAssertEqual(morph.frame(at: 1).contents, 1)
    }

    func testMissingSourceAndReduceMotionNeverTranslateOrResizeTheCard() {
        let source = CGRect(x: 13, y: 29, width: 52, height: 52)
        let card = CGRect(x: 40, y: 70, width: 600, height: 300)
        for morph in [LaunchpadFolderMorph(source: nil, card: card, reduceMotion: false),
                      LaunchpadFolderMorph(source: source, card: card, reduceMotion: true)] {
            for progress: CGFloat in [0, 0.5, 1] {
                let frame = morph.frame(at: progress)
                XCTAssertEqual(frame.rect, card)
                XCTAssertEqual(frame.radius, HelmRadius.panel)
                XCTAssertEqual(frame.preview, 0)
                XCTAssertEqual(frame.plateOpacity, Double(progress))
                XCTAssertEqual(frame.contents, Double(progress))
            }
        }
    }

    func testCategoryAndLockedHiddenWellsUseTheLargeMark() throws {
        let r = LiftRig(self, apps: ["a", "b"])
        r.state.setView(.categories)
        XCTAssertTrue(r.state.categoriesShown)
        let folders = r.state.pages[r.state.page].filter(\.isLarge)
        XCTAssertGreaterThan(folders.count, 1)
        let g = r.state.geometry
        for folder in folders {
            let id = try XCTUnwrap(UUID(uuidString: folder.id))
            let source = try XCTUnwrap(r.state.folderSource(id))
            XCTAssertEqual(source.rect.width, g.largeMark - 2 * g.largeEdge, accuracy: 0.0001)
            XCTAssertEqual(source.rect.midY, source.cell.minY + g.iconTop + g.largeMark / 2, accuracy: 0.0001)
        }
        let hidden = try XCTUnwrap(r.state.folderSource(LaunchpadHiddenBlock.id))
        guard case .folder(_, _, let apps, _) = hidden.entry else { return XCTFail("missing Hidden tile") }
        XCTAssertTrue(apps.isEmpty, "the travelling lock uses only the grid's public preview")
    }
}
