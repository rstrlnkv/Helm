import AppKit
import XCTest
@testable import Module_Launchpad_UI

@MainActor
final class AnUnfocusedSearchKeepsTheFirstLetterTests: XCTestCase {
    func testPrintableInputWithoutAFieldEditorReachesSearchOnce() async throws {
        _ = NSApplication.shared
        let rig = LaunchpadRig(self, label: "first-letter-without-editor")
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        let window = LaunchpadWindow(model: rig.model)
        defer { window.close() }

        let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? LaunchpadPanel }
            .first { !before.contains(ObjectIdentifier($0)) })
        let state = try XCTUnwrap(panel.state)
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(panel.firstResponder is NSTextView)

        func key(_ text: String, flags: NSEvent.ModifierFlags = [], code: UInt16 = 2) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                          timestamp: 0, windowNumber: panel.windowNumber, context: nil,
                                          characters: text, charactersIgnoringModifiers: text,
                                          isARepeat: false, keyCode: code))
        }

        panel.sendEvent(try key("x", flags: .command))
        panel.sendEvent(try key("\u{F704}", code: 122))
        XCTAssertEqual(state.search, "")
        XCTAssertEqual(state.searchFocusRequest, 0)
        panel.sendEvent(try key("в"))
        XCTAssertEqual(state.search, "в")
        XCTAssertEqual(state.searchFocusRequest, 1)

        let editor = NSTextView()
        editor.isFieldEditor = true
        editor.string = state.search
        panel.contentView?.addSubview(editor)
        XCTAssertTrue(panel.makeFirstResponder(editor))
        XCTAssertTrue(panel.firstResponder === editor)
        editor.setSelectedRange(NSRange(location: 0, length: 1))
        panel.sendEvent(try key("x", flags: .command))
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 1, length: 0))
        XCTAssertFalse(panel.isVisible)
    }
}
