import AppKit
import XCTest
@testable import HelmApp

@MainActor
final class TheSettingsCardTests: XCTestCase {
    func testTheCardKeepsAnEightPointGutterWithoutMovingTheSidebarSeam() {
        let size = CGSize(width: 940, height: 540)
        for sidebar in [ShellGeometry.defaultSidebarWidth, ShellGeometry.railWidth] {
            let card = ShellGeometry.cardFrame(in: size, sidebarWidth: sidebar)
            XCTAssertEqual(card.minX, sidebar)
            XCTAssertEqual(card.minY, 8)
            XCTAssertEqual(size.width - card.maxX, 8)
            XCTAssertEqual(size.height - card.maxY, 8)
        }
        XCTAssertEqual(ShellGeometry.cardRadius(windowRadius: 26), 18)
        XCTAssertEqual(TabsStrip.lift / 2, 8, "the native capsule follows the card's row down")
    }

    func testThePaneSitsOnTheSystemWindowMaterialWithAnEdgeOnlyInDark() throws {
        let pane = NSView()
        let shell = ShellContentView(sidebar: NSView(), pane: pane)
        shell.frame = NSRect(x: 0, y: 0, width: 940, height: 540)
        shell.layoutSubtreeIfNeeded()

        let clip = try XCTUnwrap(pane.superview)
        let card = try XCTUnwrap(clip.superview)
        let material = try XCTUnwrap(clip.subviews.first as? NSVisualEffectView)
        XCTAssertTrue(clip.subviews.last === pane)
        XCTAssertEqual(material.frame, pane.frame)
        XCTAssertEqual(material.material, .windowBackground)
        XCTAssertEqual(material.blendingMode, .behindWindow)
        XCTAssertEqual(material.state, .followsWindowActiveState)
        XCTAssertTrue(clip.layer?.masksToBounds == true)
        XCTAssertNil(card.layer?.backgroundColor)

        shell.appearance = NSAppearance(named: .aqua)
        shell.viewDidChangeEffectiveAppearance()
        XCTAssertNil(card.layer?.borderColor)
        XCTAssertEqual(card.layer?.borderWidth, 0, "a nil layer color still draws a default black border")
        shell.appearance = NSAppearance(named: .darkAqua)
        shell.viewDidChangeEffectiveAppearance()
        XCTAssertNotNil(card.layer?.borderColor)
        XCTAssertEqual(card.layer?.borderWidth, 1, "the unmounted view defaults to 1×")
        XCTAssertNotNil(card.shadow)
    }
}
