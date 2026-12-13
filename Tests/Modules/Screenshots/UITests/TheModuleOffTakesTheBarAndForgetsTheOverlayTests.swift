import AppKit
import HelmTestSupport
import XCTest
import Module_Screenshots_Engine
@testable import Module_Screenshots_UI

/// When the module goes off, the bar leaves the screen and forgets the overlay it picked on.
@MainActor
final class TheModuleOffTakesTheBarAndForgetsTheOverlayTests: XCTestCase {
    func testTheSimulatedRefusalDoesNotPresentARealToast() throws {
        let box = try PanelRig.rig(in: self)
        let toast = box.controller.toast
        toast.showRefusal(.captureFailed)
        XCTAssertNotNil(toast.model.refusal)
        XCTAssertNil(toast.panel)
    }

    func testCancellingThePanelKeepsThePreviousClipboardOnlyShot() throws {
        let box = try PanelRig.rig(in: self)
        let controller = box.controller
        let picture = try ShotToastRig.picture(width: 400, height: 300)
        let id = controller.toast.model.add(picture, caption: ScStr.copied, file: nil, full: picture)
        controller.begin(.panel)
        XCTAssertTrue(controller.isBusy)
        controller.bar.model.cancel()
        XCTAssertFalse(controller.isBusy)
        XCTAssertEqual(controller.toast.model.current?.id, id)
        XCTAssertTrue(controller.toast.fullPicture() === picture)
        controller.cancel()
        XCTAssertTrue(controller.toast.model.shots.isEmpty)
    }

    private func standingBar() -> BarPanel? {
        NSApplication.shared.windows.compactMap { $0 as? BarPanel }.last { $0.isVisible }
    }

    func testWhenTheModuleGoesOffTheBarIsGoneAndForgetsTheOverlay() async throws {
        let box = try PanelRig.rig(in: self, presentBar: { $0.show() })
        box.controller.begin(.panel)
        box.controller.bar.model.choose(.window)
        await waitUntil("the overlay opened") { box.held.overlay != nil }
        box.controller.cancel()
        XCTAssertNil(standingBar())
        XCTAssertFalse(box.controller.bar.selecting)
        XCTAssertFalse(try XCTUnwrap(box.held.overlay).isOpen)
    }
}
