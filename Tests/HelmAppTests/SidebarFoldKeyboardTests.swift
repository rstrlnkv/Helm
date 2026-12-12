import AppKit
import HelmAppStrings
import HelmRuntime
import HelmTestSupport
import HelmUI
import SwiftUI
import XCTest
@testable import HelmApp

@MainActor
final class SidebarFoldKeyboardTests: XCTestCase {
    func testSpaceAndReturnToggleBothWaysAndKeepTheVisibleButtonFocused() throws {
        _ = NSApplication.shared
        let fold = Fold()
        let model = SettingsModel(host: .shared)
        let frame = NSRect(x: 0, y: 0, width: ShellGeometry.defaultSidebarWidth, height: 360)
        let host = NSHostingView(rootView: SidebarFixture(model: model, fold: fold))
        let window = KeyWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = host
        host.frame = frame
        defer { window.contentView = nil }

        func settle() {
            for _ in 0..<12 {
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }

        func send(_ characters: String, code: UInt16, repeatKey: Bool = false) throws {
            for kind in [NSEvent.EventType.keyDown, .keyUp] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: kind, location: .zero, modifierFlags: [],
                                                          timestamp: 0, windowNumber: window.windowNumber,
                                                          context: nil, characters: characters,
                                                          charactersIgnoringModifiers: characters,
                                                          isARepeat: repeatKey, keyCode: code))
                window.sendEvent(event)
            }
            settle()
        }

        settle()
        let button = try XCTUnwrap(host.everyView(ofType: NSButton.self).first {
            $0.accessibilityLabel() == AppStr.hideSidebar
        })
        XCTAssertEqual(button.accessibilityRole(), .button)
        // Establish AppKit focus without changing the host's keyboard navigation setting.
        XCTAssertTrue(window.makeFirstResponder(button))
        XCTAssertTrue(window.firstResponder === button)
        let expandedFrame = button.convert(button.bounds, to: host)
        XCTAssertTrue(host.bounds.contains(expandedFrame))

        for (characters, code): (String, UInt16) in [(" ", 49), ("\r", 36)] {
            let flips = fold.flips
            try send(characters, code: code)
            XCTAssertEqual(fold.flips, flips + 1)
            XCTAssertTrue(window.firstResponder === button)
            XCTAssertEqual(button.accessibilityLabel(), AppStr.showSidebar)
            let railFrame = button.convert(button.bounds, to: host)
            XCTAssertTrue(host.bounds.contains(railFrame))
            XCTAssertLessThan(railFrame.maxX, expandedFrame.minX)
            XCTAssertGreaterThan(railFrame.width, expandedFrame.width)

            try send(characters, code: code, repeatKey: true)
            XCTAssertEqual(fold.flips, flips + 1)

            try send(characters, code: code)
            XCTAssertEqual(fold.flips, flips + 2)
            XCTAssertTrue(window.firstResponder === button)
            XCTAssertEqual(button.accessibilityLabel(), AppStr.hideSidebar)
            XCTAssertEqual(button.convert(button.bounds, to: host), expandedFrame)
        }
        XCTAssertEqual(model.selection, .general)
        XCTAssertFalse(window.isVisible)
    }

    private final class KeyWindow: NSWindow {
        override var isKeyWindow: Bool { true }
    }

    private final class Fold: ObservableObject {
        @Published private(set) var flips = 0
        var collapsed: Bool { !flips.isMultiple(of: 2) }

        func toggle() { flips += 1 }
    }

    private struct SidebarFixture: View {
        let model: SettingsModel
        @ObservedObject var fold: Fold

        var body: some View {
            ShellSidebar(model: model, collapsed: fold.collapsed, expandedWidth: ShellGeometry.defaultSidebarWidth,
                         windowRadius: 16, toggleCollapsed: fold.toggle)
                .environment(\.helmFullDiskAccessProbe, { .granted })
                .frame(width: fold.collapsed ? ShellGeometry.railWidth : ShellGeometry.defaultSidebarWidth)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
