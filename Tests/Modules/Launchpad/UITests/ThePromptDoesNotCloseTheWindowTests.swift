import AppKit
import HelmRuntime
import HelmTestSupport
import XCTest
@testable import Module_Launchpad_Engine
@testable import Module_Launchpad_UI

/// The system's Touch ID dialog takes the key from the panel and is another app coming forward: neither ends the window while the
/// prompt is up, both do once it is gone, and a window that closes inside the prompt opens nothing when the answer arrives late.
/// Runs the real panel (tiny, far off the screens) over a fake prompt; the real port is never built.
@MainActor
final class ThePromptDoesNotCloseTheWindowTests: XCTestCase {
    private var windows: [LaunchpadWindow] = []
    private var manuallyKeyedPanel: LaunchpadPanel?
    private let workspaceNotifications = NotificationCenter()

    override func setUp() async throws { _ = NSApplication.shared }

    override func tearDown() async throws {
        for w in windows { w.close() }
        if let panel = manuallyKeyedPanel {
            // Closing a never-ordered panel does not undo a direct becomeKey(). The close already removed its resign handler.
            if panel.isKeyWindow { panel.resignKey() }
            XCTAssertFalse(panel.isKeyWindow, "the never-ordered panel retained its manually assigned key status")
            manuallyKeyedPanel = nil
        }
        windows = []
        await grace(0.3)
    }

    private struct Made { let window: LaunchpadWindow; let panel: LaunchpadPanel; let fake: FakeAuthPort; let state: LaunchpadScreenState }

    private func make(_ label: String) async throws -> Made {
        let rig = LaunchpadRig(self, label: label)
        rig.model.setViewMode(.categories)
        let fake = FakeAuthPort(.slow)
        rig.model.makeAuth = { fake }
        let before = Set(NSApp.windows.compactMap { $0 as? LaunchpadPanel }.map(ObjectIdentifier.init))
        // Feed the real ender from the fixture, not from unrelated app switches during setup.
        let window = LaunchpadWindow(model: rig.model, workspaceNotifications: workspaceNotifications)
        windows.append(window)
        let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? LaunchpadPanel }.first { !before.contains(ObjectIdentifier($0)) })
        panel.setFrame(CGRect(x: -20000, y: -20000, width: 40, height: 40), display: false)
        window.present()
        await grace(0.9)
        return Made(window: window, panel: panel, fake: fake, state: try XCTUnwrap(panel.state, "the panel closed during prompt fixture setup"))
    }

    private func isOpen(_ m: Made) -> Bool { m.panel.state != nil }

    func testTheFirstKeyReachesSearchWithoutAClick() async throws {
        let rig = LaunchpadRig(self, label: "initial-key")
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        let window = LaunchpadWindow(model: rig.model)
        windows.append(window)
        let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? LaunchpadPanel }.first { !before.contains(ObjectIdentifier($0)) })
        let state = try XCTUnwrap(panel.state)
        panel.contentView?.layoutSubtreeIfNeeded()
        await grace()
        XCTAssertFalse(panel.isVisible, "the fixture does not order a window onto the desktop")
        XCTAssertFalse(panel.isKeyWindow, "the fixture starts before the key-window callback")
        XCTAssertEqual(state.searchFocusRequest, 0)
        XCTAssertTrue(state.search.isEmpty)
        XCTAssertFalse((panel.firstResponder as? NSTextView)?.isFieldEditor == true,
                       "the search field has no editor before the callback")
        // Replay the callback without asking AppKit to show or make the panel key.
        manuallyKeyedPanel = panel
        panel.becomeKey()
        XCTAssertEqual(state.searchFocusRequest, 1, "the key-window callback must request search focus once")
        panel.contentView?.layoutSubtreeIfNeeded()
        XCTAssertTrue((panel.firstResponder as? NSTextView)?.isFieldEditor == true, "the field editor is ready within the key-window callback turn")
        XCTAssertFalse(panel.isVisible, "the key goes straight to the hidden fixture")
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: panel.windowNumber, context: nil, characters: "a",
                                               charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        panel.sendEvent(key)
        await waitUntil("the first key reaches the search query through the native editor") { state.search == "a" }
        XCTAssertFalse(panel.isVisible)
    }

    func testAKeyHandoffLeavesTheFolderNameDraftInItsEditor() async throws {
        let rig = LaunchpadRig(self, label: "rename-key-handoff")
        let folder = UUID()
        let apps = rig.catalog.reading.apps
        let layout = LaunchpadLayout(items: [.folder(.init(id: folder, name: "Original", apps: ["a", "b"])), .app("c")])
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        let window = LaunchpadWindow(model: rig.model)
        windows.append(window)
        let panel = try XCTUnwrap(NSApp.windows.compactMap { $0 as? LaunchpadPanel }.first { !before.contains(ObjectIdentifier($0)) })
        let state = try XCTUnwrap(panel.state)
        let host = try XCTUnwrap(panel.contentView)
        host.layoutSubtreeIfNeeded()
        await grace()
        manuallyKeyedPanel = panel
        panel.becomeKey()
        host.layoutSubtreeIfNeeded()
        state.update(snapshot: LaunchpadSnapshot(apps: Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) }),
                                                 order: apps.map(\.id), layout: layout, catalogComplete: true, layoutRead: .absent))
        await waitUntil("the mounted panel has loaded its arrangement") { state.mode == .grid }
        var writes: [String] = []
        state.onRename = { _, name in writes.append(name) }
        state.open(folder: folder)
        XCTAssertEqual(state.openFolder, folder)
        host.layoutSubtreeIfNeeded()
        await waitUntil("the mounted folder presentation releases its input gate") { state.folderControlsReady }
        guard state.folderControlsReady else { return }
        state.beginRenaming(selectAll: false)
        host.layoutSubtreeIfNeeded()
        await waitUntil("the mounted folder name editor has the original name") {
            (panel.firstResponder as? NSTextView)?.string == "Original"
        }
        XCTAssertTrue(state.renaming)
        state.nameDraft = "Draft"
        host.layoutSubtreeIfNeeded()
        await waitUntil("the mounted folder name editor has the draft") {
            (panel.firstResponder as? NSTextView)?.string == "Draft"
        }
        let editor = try XCTUnwrap(panel.firstResponder as? NSTextView)
        XCTAssertTrue(editor.isFieldEditor)
        editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0))

        // Replay the returning key callback without ordering the panel or tracking a desktop menu.
        let previousRequest = state.searchFocusRequest
        panel.becomeKey()
        XCTAssertNotEqual(state.searchFocusRequest, previousRequest)
        host.layoutSubtreeIfNeeded()
        await grace()
        XCTAssertTrue(panel.firstResponder === editor)
        XCTAssertEqual(editor.string, "Draft", "the key handoff stole the folder name editor")
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: panel.windowNumber, context: nil, characters: "a",
                                               charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0))
        panel.sendEvent(key)
        await waitUntil("the next key still types in the folder name editor") { state.nameDraft == "Drafta" }
        XCTAssertTrue(state.renaming)
        XCTAssertTrue(state.search.isEmpty)
        XCTAssertEqual(state.folderName, "Original")
        XCTAssertTrue(writes.isEmpty, "the key handoff committed the draft")
        XCTAssertFalse(panel.isVisible)
    }

    private func anotherApp() -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            $0.processIdentifier != ProcessInfo.processInfo.processIdentifier && $0.bundleIdentifier != nil
                && $0.bundleIdentifier != AppBuild.pairedLaunchpadHelperIdentifier
        }
    }

    private func activate(_ app: NSRunningApplication) {
        workspaceNotifications.post(name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
                                    userInfo: [NSWorkspace.applicationUserInfoKey: app])
    }

    func testTheKeyLeavingThePanelInThePromptClosesNothingAndAfterItClosesTheWindow() async throws {
        let m = try await make("prompt-resign")
        XCTAssertFalse(m.panel.isPrompting, "the control: no prompt yet")
        m.state.open(folder: LaunchpadHiddenBlock.id)
        await m.fake.waitForAsks()
        XCTAssertEqual(m.state.hidden.phase, .asking, "the control: the prompt is up")
        XCTAssertTrue(m.panel.isPrompting)
        XCTAssertTrue(m.panel.ignoresMouseEvents, "the panel takes no click while the dialog is up")
        m.panel.resignKey()
        await grace()
        XCTAssertTrue(isOpen(m), "the dialog taking the key closed the window")
        m.fake.release(.cancelled)
        await m.state.hidden.settled()
        XCTAssertFalse(m.panel.isPrompting)
        XCTAssertFalse(m.panel.ignoresMouseEvents, "the mouse is back once the dialog is gone")
        XCTAssertTrue(isOpen(m), "the control: a cancelled prompt leaves the window open")
        m.panel.resignKey()
        XCTAssertFalse(isOpen(m), "the positive twin: after the prompt a resign closes the window")
    }

    func testAnotherAppComingForwardInThePromptEndsNothingAndAfterItEndsTheWindow() async throws {
        let app = try XCTUnwrap(anotherApp(), "no other app is running to stand for the dialog")
        let m = try await make("prompt-activate")
        m.state.open(folder: LaunchpadHiddenBlock.id)
        await m.fake.waitForAsks()
        XCTAssertEqual(m.state.hidden.phase, .asking, "the control: the prompt is up")
        activate(app)
        await grace(0.4)
        XCTAssertTrue(isOpen(m), "another app coming forward in the prompt closed the window")
        m.fake.release(.failed)
        await m.state.hidden.settled()
        activate(app)
        await waitUntil("the window closes when another app comes forward after the prompt") { !isOpen(m) }
    }

    func testACloseInThePromptLeavesTheGateLockedAndALateSuccessOpensNothing() async throws {
        let m = try await make("prompt-close")
        m.state.open(folder: LaunchpadHiddenBlock.id)
        await m.fake.waitForAsks()
        XCTAssertEqual(m.state.hidden.phase, .asking, "the control: the prompt is up")
        m.window.close()
        XCTAssertEqual(m.state.hidden.phase, .locked)
        XCTAssertEqual(m.fake.cancellations, 1, "the close cancelled the ask")
        m.fake.release(.success)
        await m.state.hidden.settled()
        XCTAssertEqual(m.state.hidden.phase, .locked, "a success after the close unlocked the gate")
        XCTAssertNil(m.state.openFolder)
        XCTAssertTrue(m.state.folderApps.isEmpty)
    }
}
