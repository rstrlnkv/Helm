import AppKit
import SwiftUI
import XCTest
import HelmUI

@MainActor
final class SearchOpensInTheToolbarTests: XCTestCase {
    func testFindOpensAnEditableFieldInTheNarrowToolbar() throws {
        let app = NSApplication.shared
        let width: CGFloat = 736
        let window = KeyWindow(contentRect: CGRect(x: -2000, y: 0, width: width, height: 400),
                               styleMask: [.titled], backing: .buffered, defer: false)
        let tabs = ["General", "Log", "About Helm"].map {
            HelmHeaderTab(id: $0, title: $0, symbol: "circle")
        }
        let actions = (0..<5).map { HelmHeaderAction(id: String($0), title: "Action", symbol: "circle") {} }
        let host = NSHostingView(rootView: Color.clear
            .helmHeaderContent(HelmHeaderContent(tabs: tabs, selectedTab: .constant("Log"), actions: actions,
                                                 search: HelmHeaderQuery(prompt: "Suchen", text: .constant(""))))
            .helmCardHeader(symbol: "gearshape", tint: .blue, title: "Einstellungen", status: nil)
            .environment(\.helmBarAppearance, .flat)
            .environment(\.helmHeaderChoices, HelmHeaderChoices(pageBar: .moduleName, tabLabels: .iconsAndText))
            .frame(width: width, height: 400))
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }

        func field<V: NSView>(_ type: V.Type, in view: NSView) -> V? {
            (view as? V) ?? view.subviews.lazy.compactMap { field(type, in: $0) }.first
        }
        func settle() {
            for _ in 0..<20 {
                host.layoutSubtreeIfNeeded()
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
            }
        }
        settle()
        XCTAssertNil(field(NSSearchField.self, in: host), "search starts as a button")
        XCTAssertNil(field(NSPopUpButton.self, in: host), "the resting strip fits")
        let find = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3))
        app.sendEvent(find)
        settle()

        let search = try XCTUnwrap(field(NSSearchField.self, in: host), "Find must mount the field in the toolbar, not a popover")
        XCTAssertTrue(search.window === window)
        XCTAssertNotNil(search.currentEditor(), "Find focuses the editor")
        let menu = try XCTUnwrap(field(NSPopUpButton.self, in: host), "tabs yield to the field")
        let searchBounds = search.convert(search.bounds, to: host)
        let menuBounds = menu.convert(menu.bounds, to: host)
        XCTAssertEqual(searchBounds.midY, menuBounds.midY, accuracy: 1)
        XCTAssertEqual(searchBounds.maxX, width - 10, accuracy: 2)
        XCTAssertGreaterThan(searchBounds.width, 120)
        XCTAssertLessThan(searchBounds.width, 283)
        XCTAssertGreaterThan(searchBounds.minX, menuBounds.maxX)

        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                                  timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                  characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                                  isARepeat: false, keyCode: 53))
        editor.keyDown(with: escape)
        settle()
        XCTAssertNil(field(NSSearchField.self, in: host), "Escape returns empty search to its button")
        XCTAssertNil(field(NSPopUpButton.self, in: host), "tabs expand again when search gives back its width")
    }

    // Give the local shortcut monitor a key window without taking desktop focus.
    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }
}
