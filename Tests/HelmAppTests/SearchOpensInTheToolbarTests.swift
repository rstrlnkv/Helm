import AppKit
import SwiftUI
import XCTest
import HelmTestSupport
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

    func testOffWindowActivationPressKeepsTheSearchEditor() throws {
        let app = NSApplication.shared
        let width: CGFloat = 736
        let window = KeyWindow(contentRect: CGRect(x: -2000, y: 0, width: width, height: 400),
                               styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let host = NSHostingView(rootView: Color.clear
            .helmHeaderContent(HelmHeaderContent(search: HelmHeaderQuery(prompt: "Search", text: .constant("curl"))))
            .helmCardHeader(symbol: "gearshape", tint: .blue, title: "Settings", status: nil)
            .environment(\.helmBarAppearance, .flat)
            .frame(width: width, height: 400))
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }

        func searchField(in view: NSView) -> NSSearchField? {
            (view as? NSSearchField) ?? view.subviews.lazy.compactMap { searchField(in: $0) }.first
        }
        func settle() {
            for _ in 0..<20 {
                host.layoutSubtreeIfNeeded()
                RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.02))
            }
        }
        func press(at point: CGPoint) throws {
            window.suppressesPointerDelivery = true
            defer { window.suppressesPointerDelivery = false }
            for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                app.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                                                              timestamp: 0, windowNumber: window.windowNumber,
                                                              context: nil, eventNumber: 1, clickCount: 1, pressure: 0)))
            }
            settle()
        }

        settle()
        app.sendEvent(try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                                   timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                   characters: "f", charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3)))
        settle()
        let search = try XCTUnwrap(searchField(in: host))
        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        let selection = NSRange(location: 3, length: 1)
        editor.setSelectedRange(selection)

        let activation = NSPoint(x: -1, y: window.frame.height + 1)
        try press(at: activation)
        XCTAssertTrue(searchField(in: host) === search, "an activation press outside the window must not close search")
        XCTAssertTrue(search.currentEditor() === editor)
        XCTAssertEqual(editor.selectedRange(), selection)
        XCTAssertEqual(editor.string, "curl")

        try press(at: NSPoint(x: 80, y: 160))
        XCTAssertNil(searchField(in: host), "a click inside the window and outside the editor still closes search")
    }

    func testAnAlreadyVisibleEditorKeepsItsFocusAndSelectionAcrossWidthAndLookChanges() async throws {
        _ = NSApplication.shared
        let state = SearchHeaderState()
        let window = KeyWindow(contentRect: CGRect(x: -2000, y: 0, width: state.width, height: 400),
                               styleMask: [.titled], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .aqua)
        let host = NSHostingView(rootView: ResizableSearchHeader(state: state))
        window.contentView = host
        window.orderBack(nil)
        defer { window.orderOut(nil); window.contentView = nil }

        func mountedSearch() -> NSSearchField? {
            host.layoutSubtreeIfNeeded()
            return host.everyView(ofType: NSSearchField.self).first { $0.window === window }
        }
        await waitUntil("automatic search mounted in the wide header") { mountedSearch() != nil }
        let search = try XCTUnwrap(mountedSearch())
        let fullWidth = search.bounds.width
        XCTAssertGreaterThan(fullWidth, 200)
        XCTAssertNil(search.currentEditor(), "the field is visible before the user focuses it")
        XCTAssertTrue(window.makeFirstResponder(search))
        let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
        // Let the header receive AppKit's deferred begin-editing callback before changing its width.
        await grace()
        editor.insertText("curl tools", replacementRange: editor.selectedRange())
        await waitUntil("editing updates the page's query") { state.query == "curl tools" }
        let selection = NSRange(location: 2, length: 3)
        editor.setSelectedRange(selection)

        func checkEditor(_ phase: String) {
            XCTAssertTrue(mountedSearch() === search, "\(phase): keep the inline search field")
            XCTAssertTrue(search.currentEditor() === editor, "\(phase): keep editing in the same field")
            XCTAssertTrue(window.firstResponder === editor, "\(phase): preserve keyboard focus")
            XCTAssertEqual(editor.selectedRange(), selection, "\(phase): do not move or select all text")
            XCTAssertEqual(editor.string, "curl tools", phase)
            XCTAssertEqual(state.query, "curl tools", phase)
        }
        checkEditor("before changing the header")

        state.width = 736
        await waitUntil("the narrow header shortens the field") {
            if let width = mountedSearch()?.bounds.width { return width > 36 && width < fullWidth }
            return false
        }
        checkEditor("narrow Flat")

        state.look = .liquidGlass
        await grace()
        checkEditor("narrow Liquid Glass")

        state.width = 1100
        await waitUntil("the wide header restores the field's width") { mountedSearch()?.bounds.width == fullWidth }
        checkEditor("wide Liquid Glass")

        state.look = .flat
        await grace()
        checkEditor("back to Flat")
    }

    private final class SearchHeaderState: ObservableObject {
        @Published var query = ""
        @Published var width: CGFloat = 1100
        @Published var look = HelmBarAppearance.flat
    }

    private struct ResizableSearchHeader: View {
        @ObservedObject var state: SearchHeaderState

        var body: some View {
            let tabs = ["General", "Log", "About Helm"].map { HelmHeaderTab(id: $0, title: $0, symbol: "circle") }
            let actions = (0..<5).map { HelmHeaderAction(id: String($0), title: "Action", symbol: "circle") {} }
            Color.clear
                .helmHeaderContent(HelmHeaderContent(tabs: tabs, selectedTab: .constant("Log"), actions: actions,
                                                     search: HelmHeaderQuery(prompt: "Suchen", text: $state.query)))
                .helmCardHeader(symbol: "gearshape", tint: .blue, title: "Einstellungen", status: nil)
                .environment(\.helmHeaderInCard, true)
                .environment(\.helmBarAppearance, state.look)
                .environment(\.helmHeaderChoices, HelmHeaderChoices(pageBar: .moduleName, tabLabels: .iconsAndText,
                                                                    collapseSearch: false))
                .frame(width: state.width, height: 400)
        }
    }

    // Give the local shortcut monitor a key window without taking desktop focus.
    private final class KeyWindow: NSWindow {
        var suppressesPointerDelivery = false
        override var isKeyWindow: Bool { true }

        override func sendEvent(_ event: NSEvent) {
            // Local monitors saw the press. Do not enter native tracking with a synthetic mouse-down.
            if suppressesPointerDelivery, event.type == .leftMouseDown || event.type == .leftMouseUp { return }
            super.sendEvent(event)
        }
    }
}
