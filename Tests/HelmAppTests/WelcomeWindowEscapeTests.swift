import AppKit
import XCTest
@testable import HelmApp

@MainActor
final class WelcomeWindowEscapeTests: XCTestCase {
    private final class CloseSpy: NSObject, NSWindowDelegate {
        var count = 0
        func windowWillClose(_ notification: Notification) { count += 1 }
    }

    func testPlainEscapeClosesAnUnorderedWelcomeWindow() throws {
        _ = NSApplication.shared
        let window = WelcomeHostWindow(contentViewController: NSViewController())
        window.isReleasedWhenClosed = false
        let spy = CloseSpy()
        window.delegate = spy
        XCTAssertFalse(window.isVisible)

        func escape(_ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                          timestamp: 0, windowNumber: window.windowNumber,
                                          context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}",
                                          isARepeat: false, keyCode: 53))
        }

        window.sendEvent(try escape(.command))
        XCTAssertEqual(spy.count, 0)
        window.sendEvent(try escape())
        XCTAssertEqual(spy.count, 1)
    }
}
