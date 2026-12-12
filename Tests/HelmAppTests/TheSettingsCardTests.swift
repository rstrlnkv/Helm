import AppKit
import HelmRuntime
import XCTest
@testable import HelmApp

@MainActor
final class TheSettingsCardTests: XCTestCase {
    func testTrafficLightsMorphBetweenNativeButtonsAndTheClosedCapsule() throws {
        let home = CGRect(x: 19, y: 16, width: 62, height: 16)
        let expanded = try XCTUnwrap(ShellWindowButtons.placed(home: home, rail: false, toolbar: true))
        let folded = try XCTUnwrap(ShellWindowButtons.placed(home: home, rail: true, toolbar: true))
        let capsule = try XCTUnwrap(folded.capsule)
        let halfway = try XCTUnwrap(ShellWindowButtons.foldAppearance(home: home, amount: 0.5, toolbar: true))
        XCTAssertEqual(halfway.offset.width, (expanded.offset.width + folded.offset.width) / 2)
        XCTAssertEqual(halfway.plate.width, (capsule.open.width + capsule.closed.width) / 2)
        XCTAssertEqual(halfway.buttons, 0.5)
        XCTAssertEqual(halfway.dots, 0.5)
        XCTAssertEqual(ShellGeometry.capsuleFoldAmount(sidebarWidth: 200, expandedWidth: 200), 0)
        XCTAssertEqual(ShellGeometry.capsuleFoldAmount(sidebarWidth: 128, expandedWidth: 200), 0.5)
        XCTAssertEqual(ShellGeometry.capsuleFoldAmount(sidebarWidth: 56, expandedWidth: 200), 1)
    }

    func testOnlyTheMiddleOfTheExpandedSeamInterceptsResizeInput() throws {
        let sidebar = NSView()
        let pane = NSView()
        let shell = ShellContentView(sidebar: sidebar, pane: pane)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1100, height: 540),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = shell
        shell.layoutSubtreeIfNeeded()

        let seam = NSPoint(x: sidebar.frame.maxX, y: 270)
        let middle = try XCTUnwrap(shell.hitTest(seam) as? SidebarResizeHandle)
        XCTAssertEqual(middle.frame, NSRect(x: seam.x - 20, y: seam.y - 64, width: 40, height: 128))
        middle.updateTrackingAreas()
        XCTAssertTrue(middle.trackingAreas.contains { $0.options.contains(.inVisibleRect) })
        XCTAssertTrue(middle === shell.hitTest(NSPoint(x: seam.x - 11, y: seam.y + 32)))
        XCTAssertFalse(middle === shell.hitTest(NSPoint(x: seam.x, y: seam.y + 40)))
        XCTAssertFalse(middle === shell.hitTest(NSPoint(x: seam.x, y: seam.y - 100)))
        middle.layoutSubtreeIfNeeded()
        let pill = try XCTUnwrap(middle.layer?.sublayers?.first)
        XCTAssertEqual(pill.frame.width, 4)
        XCTAssertEqual(middle.frame.minX + pill.frame.maxX, seam.x - 3)
        XCTAssertEqual(pill.opacity, 0)
        let backing = InMemoryKeyValueStore()
        let store = AppSettings.store.over(backing)
        shell.didResizeSidebar = { AppSettings.setSidebarWidth($0, in: store) }
        var reportedWidths: [CGFloat] = []
        shell.sidebarExpandedWidthDidChange = { reportedWidths.append($0) }
        func event(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: seam.y),
                                           modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                           context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        middle.mouseDown(with: try event(.leftMouseDown, x: seam.x + 3))
        XCTAssertEqual(pill.opacity, 0.55)
        middle.mouseDragged(with: try event(.leftMouseDragged, x: seam.x + 63))
        shell.layoutSubtreeIfNeeded()
        XCTAssertEqual(sidebar.frame.width, 260)
        XCTAssertEqual(AppSettings.sidebarWidth(in: store), 200)
        XCTAssertEqual(reportedWidths, [260])
        middle.mouseUp(with: try event(.leftMouseUp, x: seam.x + 63))
        XCTAssertEqual(AppSettings.sidebarWidth(in: AppSettings.store.over(backing)), 260)
        shell.fold(to: ShellGeometry.railWidth, animated: false)
        shell.layoutSubtreeIfNeeded()
        XCTAssertFalse(middle === shell.hitTest(NSPoint(x: sidebar.frame.maxX, y: seam.y)))
        XCTAssertEqual(pill.opacity, 0)
        XCTAssertEqual(reportedWidths, [260], "folding must not publish the width of the moving seam")
        shell.fold(to: AppSettings.sidebarWidth(in: store), animated: false)
        shell.layoutSubtreeIfNeeded()
        XCTAssertEqual(sidebar.frame.width, 260)
        XCTAssertEqual(reportedWidths, [260])
    }

    func testMountedTrafficLightsFoldAndUnfoldWithoutMovingTheirHome() throws {
        final class Content: NSView { override var isFlipped: Bool { true } }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 940, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        let shell = Content(frame: CGRect(x: 0, y: 0, width: 940, height: 540))
        window.contentView = shell
        let lights = ShellWindowButtons()
        shell.addSubview(lights.capsule)
        lights.attach(to: window)
        defer { lights.attach(to: nil) }
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        lights.place(foldAmount: 0)
        let expandedOrigin = close.frame.origin
        var widths: [CGFloat] = []
        for amount in [CGFloat(0.25), 0.5, 1, 0.5, 0] {
            lights.place(foldAmount: amount)
            XCTAssertEqual(close.alphaValue, 1 - amount)
            XCTAssertEqual(lights.capsule.isHidden, amount == 0)
            if amount > 0 {
                widths.append(try XCTUnwrap(lights.capsule.subviews.first as? NSGlassEffectView).frame.width)
            }
        }
        XCTAssertGreaterThan(widths[0], widths[1])
        XCTAssertGreaterThan(widths[1], widths[2])
        XCTAssertEqual(widths[1], widths[3])
        XCTAssertEqual(close.frame.origin, expandedOrigin)
    }

    func testNarrowingTheWindowLimitsTheSidebarWithoutForgettingItsWidth() {
        let sidebar = NSView()
        let shell = ShellContentView(sidebar: sidebar, pane: NSView())
        shell.frame.size = CGSize(width: 940, height: 540)
        shell.fold(to: 280, animated: false)
        shell.layoutSubtreeIfNeeded()
        XCTAssertEqual(sidebar.frame.width, 200)
        shell.frame.size.width = 1100
        shell.layoutSubtreeIfNeeded()
        XCTAssertEqual(sidebar.frame.width, 280)
    }

    func testTheCardKeepsAFourPointGutterWithoutMovingTheSidebarSeam() {
        let size = CGSize(width: 940, height: 540)
        for sidebar in [ShellGeometry.defaultSidebarWidth, ShellGeometry.railWidth] {
            let card = ShellGeometry.cardFrame(in: size, sidebarWidth: sidebar)
            XCTAssertEqual(card.minX, sidebar)
            XCTAssertEqual(card.minY, 4)
            XCTAssertEqual(size.width - card.maxX, 4)
            XCTAssertEqual(size.height - card.maxY, 4)
        }
        XCTAssertEqual(ShellGeometry.cardRadius(windowRadius: 26), 22)
        XCTAssertEqual(TabsStrip.lift / 2, 4, "the native capsule follows the card's row down")
    }

    func testNavigationRowsUseTheWindowRadiusMinusTheirInsetUpToHalfTheirHeight() {
        XCTAssertEqual(ShellSidebar.rowRadius(windowRadius: 16), 6)
        XCTAssertEqual(ShellSidebar.rowRadius(windowRadius: 26), 16)
        XCTAssertEqual(ShellSidebar.rowRadius(windowRadius: 48), 18)
        XCTAssertEqual(ShellSidebar.rowRadius(windowRadius: 5), 0)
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

        shell.appearance = NSAppearance(named: .darkAqua)
        shell.viewDidChangeEffectiveAppearance()
        XCTAssertNotNil(card.layer?.borderColor)
        XCTAssertEqual(card.layer?.borderWidth, 1, "the unmounted view defaults to 1×")

        shell.appearance = NSAppearance(named: .aqua)
        shell.viewDidChangeEffectiveAppearance()
        XCTAssertNil(card.layer?.borderColor)
        XCTAssertEqual(card.layer?.borderWidth, 0, "a nil layer color still draws a default black border")
        XCTAssertNotNil(card.shadow)
    }
}
