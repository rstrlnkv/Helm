import AppKit
import HelmRuntime
import HelmUI
import XCTest
@testable import HelmApp

@MainActor
final class TheDeveloperWindowGeometryTests: XCTestCase {
    func testOnlyTheTenthBuildNumberPressUnlocksGeometryInBothAppBundles() {
        let store = NamespacedStore(namespace: "app", backing: InMemoryKeyValueStore())
        let dev = DevWindowGeometry(store: store, bundleID: AppBuild.devIdentifier)
        for _ in 0..<9 {
            dev.pressBuildNumber()
            XCTAssertFalse(dev.isUnlocked)
        }
        dev.pressBuildNumber()
        XCTAssertTrue(dev.isUnlocked)
        dev.pressBuildNumber()
        XCTAssertTrue(dev.isUnlocked)
        XCTAssertFalse(DevWindowGeometry(store: store, bundleID: AppBuild.devIdentifier).isUnlocked)

        let shipped = DevWindowGeometry(store: store, bundleID: AppBuild.releaseIdentifier)
        for _ in 0..<9 { shipped.pressBuildNumber() }
        XCTAssertFalse(shipped.isUnlocked)
        shipped.pressBuildNumber()
        XCTAssertTrue(shipped.isUnlocked)
        XCTAssertFalse(DevWindowGeometry(store: store, bundleID: AppBuild.releaseIdentifier).isUnlocked)
        let unrelated = DevWindowGeometry(store: store, bundleID: nil)
        for _ in 0..<10 { unrelated.pressBuildNumber() }
        XCTAssertFalse(unrelated.isUnlocked)
    }

    func testGeometryOverridesSurviveReopeningEvenWhenTheControlsAreHidden() {
        let store = NamespacedStore(namespace: "app", backing: InMemoryKeyValueStore())
        let dev = DevWindowGeometry(store: store, bundleID: AppBuild.devIdentifier)
        XCTAssertEqual(dev.preferences.insetPoints(scale: 2), 4)
        dev.setInset(11)
        dev.setWindowRadius(36)
        let reopened = DevWindowGeometry(store: store, bundleID: AppBuild.devIdentifier)
        XCTAssertEqual(reopened.preferences.insetPoints(scale: 2), 5.5)
        XCTAssertEqual(reopened.preferences.insetPoints(scale: 1), 11)
        XCTAssertEqual(reopened.preferences.windowRadius, 36)
        XCTAssertFalse(reopened.isUnlocked)
        let shipped = DevWindowGeometry(store: store, bundleID: AppBuild.releaseIdentifier)
        XCTAssertEqual(shipped.preferences.insetPoints(scale: 2), 5.5)
        XCTAssertEqual(shipped.preferences.windowRadius, 36)
        dev.setInset(0)
        XCTAssertEqual(dev.preferences.insetPoints(scale: 2), 0)
        dev.setInset(nil)
        dev.setWindowRadius(nil)
        XCTAssertEqual(dev.preferences.insetPoints(scale: 2), 4)
        XCTAssertNil(dev.preferences.windowRadius)
    }

    func testTheMountedCardUsesTheSameInsetForItsFrameAndCorner() throws {
        let pane = NSView()
        let shell = ShellContentView(sidebar: NSView(), pane: pane)
        shell.frame = NSRect(x: 0, y: 0, width: 940, height: 540)
        shell.fold(to: ShellGeometry.defaultSidebarWidth, animated: false)
        shell.setCardInset(5.5)
        shell.layoutSubtreeIfNeeded()
        let clip = try XCTUnwrap(pane.superview)
        let card = try XCTUnwrap(clip.superview)
        XCTAssertEqual(card.frame, CGRect(x: 200, y: 5.5, width: 734.5, height: 529))
        if #available(macOS 27, *) {
            XCTAssertEqual(clip.layer?.cornerRadius, HelmRadius.window - 5.5)
            XCTAssertEqual(card.layer?.cornerRadius, clip.layer?.cornerRadius)
        }
        XCTAssertEqual(ShellGeometry.cardRadius(windowRadius: 5, inset: 5.5), 0)
    }
}
