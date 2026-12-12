import AppKit
import HelmTestSupport
import HelmUI
import SwiftUI
import XCTest
@testable import HelmApp

@MainActor final class RetainedSettingsPagesTests: DisabledScansTestCase {
    // Exercise the real detail and its off-screen idle gate without ordering a window in.
    private final class BenchWindow: NSWindow { override var isVisible: Bool { true } }

    func testGeneralAndAboutKeepTheirScrollViewsButExposeOnlyTheSelectedPage() throws {
        _ = freshMac(cached: true)
        let model = SettingsModel(host: .shared)
        model.selection = .log
        var probeCalls = 0
        let toolbar = SettingsToolbar()
        let shell = SettingsShellViewController(model: model, band: .running, tabs: toolbar.sink,
                                                fullDiskAccessProbe: { probeCalls += 1; return .denied })
        let window = BenchWindow(contentViewController: shell)
        defer { window.contentViewController = nil }
        window.setContentSize(NSSize(width: 940, height: 660))
        let detail = try XCTUnwrap(shell.children.last?.view)
        func settle() {
            for _ in 0..<12 {
                window.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
        func visibleScroll() throws -> NSScrollView {
            try XCTUnwrap(detail.everyView(ofType: NSScrollView.self).first { !$0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 300 })
        }
        func checkAX(_ visible: NSScrollView, line: UInt = #line) {
            // Both real page roots have a scroll area. The advertised descendants must include
            // the selected one and *only* that one, without filtering by NSView visibility here.
            XCTAssertEqual(accessibleScrollAreas(in: detail), [ObjectIdentifier(visible)], line: line)
        }
        settle()
        XCTAssertTrue(model.pageHasSearch && model.pageHasTabs)
        XCTAssertFalse(detail.everyView(ofType: NSScrollView.self).contains { $0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 300 },
                       "direct Journal entry must not prepare General or About")
        let initialProbes = probeCalls
        model.selection = .general
        settle()
        XCTAssertGreaterThan(probeCalls, initialProbes, "General prepares only on first visit")
        let general = try visibleScroll()
        checkAX(general)
        let warmAbout = try XCTUnwrap(detail.everyView(ofType: NSScrollView.self).first {
            $0.isHiddenOrHasHiddenAncestor && $0.bounds.width > 300 && $0.documentView != nil
        }, "About must have real content at the viewport size before its first selection")
        model.selection = .about
        settle()
        let about = try visibleScroll()
        XCTAssertTrue(about === warmAbout)
        XCTAssertFalse(general === about)
        checkAX(about)
        XCTAssertTrue(general.window === window && general.isHiddenOrHasHiddenAncestor)
        model.selection = .general
        settle()
        XCTAssertTrue(try visibleScroll() === general)
        XCTAssertTrue(about.window === window && about.isHiddenOrHasHiddenAncestor)
        checkAX(general)
        model.selection = .log
        settle()
        XCTAssertTrue(general.window === window && general.isHiddenOrHasHiddenAncestor)
        XCTAssertTrue(about.window === window && about.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(accessibleScrollAreas(in: detail).contains(ObjectIdentifier(general)))
        XCTAssertFalse(accessibleScrollAreas(in: detail).contains(ObjectIdentifier(about)))
        let probesBeforeReturn = probeCalls
        XCTAssertTrue(model.pageHasSearch && model.pageHasTabs)
        model.selection = .about
        settle()
        XCTAssertTrue(try visibleScroll() === about, "returning from Journal must reuse the prepared page")
        XCTAssertEqual(probeCalls, probesBeforeReturn, "returning must not remount General and re-probe permissions")
        XCTAssertFalse(model.pageHasSearch)
        XCTAssertTrue(model.pageHasTabs)
        checkAX(try visibleScroll())
        XCTAssertGreaterThan(probeCalls, 0)
    }

    func testCardReceivesScrollOnlyFromTheSelectedPage() throws {
        let keychain = freshMac(cached: true)
        let geometry = DevWindowGeometry(bundleID: nil)
        var scrolled = false, probeCalls = 0
        func root(general: Bool) -> some View {
            SettingsPageHosts(showGeneral: general, devGeometry: geometry)
                .helmCardHeader(symbol: "gearshape", tint: .blue, title: "Settings", status: nil)
                .onPreferenceChange(HelmPageScrolledKey.self) { scrolled = $0 }
                .environment(\.helmFullDiskAccessProbe, { probeCalls += 1; return .denied })
                .helmRoot()
        }
        let host = NSHostingController(rootView: root(general: false))
        host.sizingOptions = []
        host.safeAreaRegions = []
        let window = NSWindow(contentViewController: host)
        defer { window.contentViewController = nil }
        window.setContentSize(NSSize(width: 940, height: 410))
        func settle() {
            for _ in 0..<12 {
                host.view.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
            }
        }
        settle()
        XCTAssertNotNil(host.view.everyView(ofType: NSScrollView.self).first { !$0.isHiddenOrHasHiddenAncestor })
        XCTAssertEqual(probeCalls, 0, "direct About entry must not probe General's permissions")
        XCTAssertEqual(keychain.reads, 0, "direct About entry must not read General's sealed settings")
        host.rootView = root(general: true)
        settle()
        XCTAssertGreaterThan(keychain.reads, 0, "selecting General must read its sealed settings")
        let general = try XCTUnwrap(host.view.everyView(ofType: NSScrollView.self).first { !$0.isHiddenOrHasHiddenAncestor })
        XCTAssertFalse(scrolled)
        let clip = general.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + 64))
        general.reflectScrolledClipView(clip)
        settle()
        XCTAssertTrue(scrolled)
        host.rootView = root(general: false)
        settle()
        XCTAssertFalse(scrolled, "the hidden General must not darken About's header")
        host.rootView = root(general: true)
        settle()
        XCTAssertTrue(scrolled, "the retained offset must restore General's header")
        XCTAssertGreaterThan(probeCalls, 0)
    }

    private func accessibleScrollAreas(in root: NSView) -> Set<ObjectIdentifier> {
        var visited = Set<ObjectIdentifier>(), areas = Set<ObjectIdentifier>()
        let getter = NSSelectorFromString("accessibilityAttributeValue:")
        func walk(_ node: NSObject) {
            guard visited.insert(ObjectIdentifier(node)).inserted, node.responds(to: getter) else { return }
            if node is NSScrollView { areas.insert(ObjectIdentifier(node)) }
            let children = node.perform(getter, with: "AXChildren")?.takeUnretainedValue() as? [NSObject]
            for child in children ?? [] { walk(child) }
        }
        walk(root)
        return areas
    }
}
