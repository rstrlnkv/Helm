import AppKit
import HelmTestSupport
import HelmUI
import SwiftUI
import XCTest
@testable import HelmApp

/// **Under Liquid Glass the settings window's page tabs are a system toolbar item (`SettingsToolbar`); under Flat
/// the toolbar is worn with no items; the window's three buttons stand at one place under both.** Driven on an offscreen window
/// and the sink the pane gets, with no screen.
@MainActor
final class ThePageTabsAreTheToolbarsUnderGlassTests: XCTestCase {

    private func tabs(_ ids: [String], attention: String? = nil) -> [HelmHeaderTab] {
        ids.map { HelmHeaderTab(id: $0, title: "Tab " + $0, symbol: "circle", needsAttention: $0 == attention,
                                 attentionNote: $0 == attention ? "Look" : nil) }
    }

    private func declaration(_ ids: [String], selected: String = "a", attention: String? = nil,
                             picked: @escaping (String) -> Void = { _ in }) -> HelmTabsDeclaration {
        HelmTabsDeclaration(tabs: tabs(ids, attention: attention), selected: selected, enabled: true,
                            style: .text, increasedContrast: false, select: picked)
    }

    private func window() -> NSWindow {
        NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
                 styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: true)
    }

    func testEachSegmentIsItsOwnWordWiderThanThePaddingAndIconsAreTheirSharedWidths() {
        let widths = HelmTabsMetrics.widths(tabs(["a", "b"]), .text)
        XCTAssertEqual(widths.count, 2)
        XCTAssertTrue(widths.allSatisfy { $0 > 24 })
        // Icons: a tab is 38; the first and the last give up the track's inset against the plate, a gap's half is shared.
        XCTAssertEqual(HelmTabsMetrics.widths(tabs(["a", "b", "c"]), .icons), [35.5, 43, 35.5])
    }

    func testTheStripFollowsEachDeclarationInCountLabelsDotsAndHiding() {
        let toolbar = SettingsToolbar()
        toolbar.attach(to: window())
        let owner = UUID()
        let strip = toolbar.stripForTesting

        toolbar.sink.declare(owner, declaration(["a", "b", "c"], attention: "b"))
        XCTAssertEqual(strip.segmentCountForTesting, 3)
        XCTAssertEqual((0..<3).map { strip.labelForTesting($0) }, ["Tab a", "Tab b", "Tab c"])
        XCTAssertEqual((0..<3).map { strip.hasDotForTesting($0) }, [false, true, false])
        XCTAssertEqual(strip.selectedSegmentForTesting, 0)

        toolbar.sink.declare(owner, declaration(["a", "b"], selected: "b"))
        XCTAssertEqual(strip.segmentCountForTesting, 2)
        XCTAssertEqual((0..<2).map { strip.hasDotForTesting($0) }, [false, false])
        XCTAssertEqual(strip.selectedSegmentForTesting, 1)

        XCTAssertEqual(toolbar.itemIdentifiersForTesting, [SettingsToolbar.leadID, SettingsToolbar.tabsID])

        toolbar.sink.declare(owner, nil)
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, [], "no declaration, no items: a hidden item zooms in when shown")
    }

    func testTheNativeTrackAndAccessibleSegmentsFollowTheCardInsetWithoutReplacingTheControl() throws {
        let strip = TabsStrip()
        strip.apply(declaration(["a", "b"], selected: "b", attention: "b"))
        let control = try XCTUnwrap(strip.everyView(ofType: NSSegmentedControl.self).first)
        let before = strip.trackGeometry(in: strip).frame
        let element = try XCTUnwrap(strip.accessibilityChildren()?.first as? NSAccessibilityElement)
        let beforeHit = element.accessibilityFrameInParentSpace()

        strip.setCardInset(5.5)
        let after = strip.trackGeometry(in: strip).frame
        XCTAssertEqual(after, before.offsetBy(dx: 0, dy: 3))
        XCTAssertEqual(element.accessibilityFrameInParentSpace(), beforeHit.offsetBy(dx: 0, dy: 3))
        XCTAssertTrue(strip.everyView(ofType: NSSegmentedControl.self).first === control)
        XCTAssertEqual(control.selectedSegment, 1)
        XCTAssertTrue(strip.hasDotForTesting(1))
    }

    func testMountedGlassTabsMatchTheirFittingWidth() async throws {
        _ = NSApplication.shared
        let window = window()
        window.setFrameOrigin(NSPoint(x: -2000, y: 0))
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.appearance = NSAppearance(named: .aqua)
        let toolbar = SettingsToolbar()
        toolbar.attach(to: window)
        window.orderBack(nil)
        defer { window.orderOut(nil) }

        func mountedControl() -> NSSegmentedControl? {
            window.toolbar?.items.first { $0.itemIdentifier == SettingsToolbar.tabsID }?.view?
                .everyView(ofType: NSSegmentedControl.self).first { $0.window === window }
        }

        let owner = UUID()
        for style in [HeaderTabLabels.icons, .iconsAndText, .text] {
            for ids in [["a", "b"], ["a", "b", "c"]] {
                let scenario = "\(ids.count) tabs, \(style)"
                let symbols = ["camera.viewfinder", "pencil.tip.crop.circle", "command"]
                let list = zip(ids, symbols).map { id, symbol in
                    HelmHeaderTab(id: id, title: "Tab " + id, symbol: symbol,
                                  needsAttention: id == ids.last, attentionNote: id == ids.last ? "Look" : nil)
                }
                func declare(selected: String, enabled: Bool = true) {
                    toolbar.sink.declare(owner, HelmTabsDeclaration(tabs: list, selected: selected, enabled: enabled,
                                                                    style: style, increasedContrast: false, select: { _ in }))
                }

                declare(selected: "a")
                await waitUntil("laid-out toolbar control: \(scenario)") {
                    window.layoutIfNeeded()
                    guard let control = mountedControl() else { return false }
                    control.superview?.layoutSubtreeIfNeeded()
                    return control.segmentCount == ids.count && !control.bounds.isEmpty
                }
                let control = try XCTUnwrap(mountedControl(), scenario)
                let segments = 0..<control.segmentCount
                XCTAssertEqual(control.segmentCount, ids.count, scenario)
                XCTAssertEqual(control.selectedSegment, 0, scenario)
                XCTAssertEqual(segments.map { style == .icons ? control.toolTip(forSegment: $0) : control.label(forSegment: $0) },
                               ids.map { "Tab " + $0 }, scenario)
                XCTAssertEqual(segments.map { control.image(forSegment: $0) != nil },
                               ids.map { _ in style != .text }, scenario)
                XCTAssertEqual(segments.map { toolbar.stripForTesting.hasDotForTesting($0) },
                               ids.map { $0 == ids.last }, scenario)
                XCTAssertTrue(control.isEnabled, scenario)
                try assertGlassImages(control, tabs: list, style: style, scenario: scenario)
                if #available(macOS 27, *) {
                    XCTAssertEqual(control.role, .tabs, "\(scenario): native segmented control role must be .tabs")
                    XCTAssertEqual(control.bounds.width, control.fittingSize.width, accuracy: 0.5,
                                   "\(scenario): mounted width must match the native fitting width")
                    try assertGlassOverlays(toolbar.stripForTesting, control: control, tabs: list,
                                            style: style, scenario: scenario)
                }

                declare(selected: "b")
                window.layoutIfNeeded()
                let selected = try XCTUnwrap(mountedControl(), scenario)
                XCTAssertTrue(selected === control, "\(scenario): changing selection must keep the mounted control")
                XCTAssertEqual(selected.selectedSegment, 1, scenario)

                declare(selected: "b", enabled: false)
                let disabled = try XCTUnwrap(mountedControl(), scenario)
                XCTAssertFalse(disabled.isEnabled, scenario)
            }
        }
    }

    func testMountedGlassTabsKeepTheControlAndSelectionAcrossLabelFormats() async throws {
        _ = NSApplication.shared
        let toolbar = SettingsToolbar()
        let width = HeaderWidth()
        width.selected = "updates"
        let titles = ["Installed Packages", "Available Updates", "Package History"]
        let list = zip(["installed", "updates", "history"], titles).map { id, title in
            HelmHeaderTab(id: id, title: title, symbol: "circle", needsAttention: id == "history",
                          attentionNote: id == "history" ? "Review changes" : nil)
        }
        let page = ResizableHeader(width: width, tabs: list)
            .environment(\.helmBarAppearance, .liquidGlass)
            .environment(\.helmTabsSink, toolbar.sink)
        let mount = MountedRender(page, width: 900, height: 400, appearance: .aqua)
        let window = try XCTUnwrap(mount.window)
        window.setFrameOrigin(NSPoint(x: -2000, y: 0))
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        toolbar.attach(to: window)
        window.orderBack(nil)
        defer { window.orderOut(nil); mount.drop() }

        func mountedStrip() -> TabsStrip? {
            mount.host.layoutSubtreeIfNeeded()
            window.layoutIfNeeded()
            let strip = window.toolbar?.visibleItems?.first { $0.itemIdentifier == SettingsToolbar.tabsID }?.view as? TabsStrip
            return strip?.window === window ? strip : nil
        }
        await waitUntil("expanded Glass strip mounted") { mountedStrip() != nil }
        let firstStrip = try XCTUnwrap(mountedStrip(), "the expanded Glass strip must be in the toolbar")
        let original = try XCTUnwrap(firstStrip.everyView(ofType: NSSegmentedControl.self).first)
        for style in [HeaderTabLabels.text, .icons, .iconsAndText, .text] {
            width.labels = style
            let expectedLabel = style == .icons ? "" : "Available Updates"
            await waitUntil("\(style): format reached the mounted Glass strip") {
                guard let control = mountedStrip()?.everyView(ofType: NSSegmentedControl.self).first,
                      control.segmentCount == 3, !control.bounds.isEmpty else { return false }
                return control.label(forSegment: 1) == expectedLabel && (control.image(forSegment: 1) != nil) == (style != .text)
            }
            let strip = try XCTUnwrap(mountedStrip(), "\(style): keep the expanded Glass strip mounted")
            let control = try XCTUnwrap(strip.everyView(ofType: NSSegmentedControl.self).first)
            XCTAssertTrue(control === original, "\(style): a format change must not replace the mounted control")
            XCTAssertEqual(control.selectedSegment, 1, "\(style): keep the non-first selection")
            XCTAssertEqual(width.selected, "updates", "\(style): do not change the page's selection")
            XCTAssertEqual((0..<3).map { strip.hasDotForTesting($0) }, [false, false, true], "\(style)")
            let elements = try XCTUnwrap(strip.accessibilityChildren() as? [NSAccessibilityElement])
            XCTAssertEqual(elements.map { $0.accessibilityLabel() }, titles.map { Optional($0) }, "\(style)")
            XCTAssertEqual(elements.map { $0.accessibilityHelp() }, [nil, nil, "Review changes"], "\(style)")
            XCTAssertEqual(elements.map { $0.accessibilityValue() as? Int }, [0, 1, 0], "\(style)")
        }
    }

    private func assertGlassImages(_ control: NSSegmentedControl, tabs: [HelmHeaderTab],
                                   style: HeaderTabLabels, scenario: String) throws {
        guard style != .text else { return }
        let pointSize: CGFloat = style == .icons ? 15 : 13
        let configuration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .regular, scale: .medium)
        for (index, tab) in tabs.enumerated() {
            let context = "\(scenario), segment \(index)"
            let image = try XCTUnwrap(control.image(forSegment: index), context)
            if #available(macOS 27, *), style == .iconsAndText {
                let source = try XCTUnwrap(NSImage(systemSymbolName: tab.symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(configuration), context)
                // These are the mounted image metrics, not the visible gap or the drawn glyph bounds.
                var alignment = source.alignmentRect
                alignment.size.width += 4
                XCTAssertEqual(image.size, NSSize(width: source.size.width + 4, height: source.size.height),
                               "\(context): the template canvas adds 4 pt of width and keeps the source height")
                XCTAssertEqual(image.alignmentRect, alignment, "\(context): preserve the symbol baseline and add 4 pt of alignment width")
                XCTAssertTrue(image.isTemplate, "\(context): AppKit tints the padded template")
            } else {
                XCTAssertEqual(image.symbolConfiguration, configuration,
                               "\(context): expected a \(pointSize) pt regular symbol at .medium scale")
            }
        }
    }

    private func assertGlassOverlays(_ strip: TabsStrip, control: NSSegmentedControl, tabs: [HelmHeaderTab],
                                     style: HeaderTabLabels, scenario: String) throws {
        let elements = try XCTUnwrap(strip.accessibilityChildren() as? [SegmentElement], scenario)
        XCTAssertEqual(elements.map { $0.accessibilityLabel() }, tabs.map { Optional($0.title) }, scenario)
        XCTAssertEqual(elements.map { $0.accessibilityHelp() }, tabs.map(\.attentionNote), scenario)
        let frames = elements.map { $0.accessibilityFrameInParentSpace() }
        let widths = HelmTabsMetrics.tabWidths(tabs, style)
        // Our accessibility targets cover the ends and split each gap in the measured AppKit geometry.
        let joins = (1..<tabs.count).map { index in
            4 + widths.prefix(index).reduce(0, +) + 5 * CGFloat(index - 1) + 2.5
        }
        XCTAssertEqual(frames.map(\.minX), [0] + joins, scenario)
        XCTAssertEqual(frames.map(\.maxX), joins + [control.bounds.width], scenario)

        let glass = try XCTUnwrap(strip.subviews.first { $0 is NSGlassEffectView }, scenario)
        let dots = strip.subviews.filter { $0 !== glass && !$0.isHidden }
        XCTAssertEqual(dots.count, 1, scenario)
        let dot = try XCTUnwrap(dots.first, scenario)
        let tab = try XCTUnwrap(tabs.last, scenario)
        let width = try XCTUnwrap(widths.last, scenario)
        let center = control.bounds.width - 4 - width / 2
        let offset = style == .icons ? 7 : HelmTabsMetrics.labelHalf(tab, style) + HelmTabsMetrics.dotGap
        XCTAssertEqual(dot.frame.minX, center + offset, accuracy: 0.5, scenario)
        XCTAssertNil(dot.hitTest(dot.frame.origin), scenario)
    }

    /// The toolbar stays installed under both looks, the same object across every flip, with no items under Flat: a
    /// re-install on each flip makes the own-glass track fragile.
    func testTheToolbarStaysInstalledAcrossEveryFlipAndHasNoItemsUnderFlat() {
        let window = window()
        let before = AppSettings.barAppearance
        defer { AppSettings.barAppearance = before }
        let toolbar = SettingsToolbar()
        toolbar.attach(to: window)
        let installed = window.toolbar
        XCTAssertNotNil(installed, "DEFECT: under Flat the toolbar is taken off the window")
        XCTAssertTrue(toolbar.isInstalledForTesting)
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, [])
        for turn in 0..<4 {
            AppSettings.barAppearance = .liquidGlass
            XCTAssertTrue(window.toolbar === installed, "Glass, turn \(turn): the same toolbar")
            AppSettings.barAppearance = .flat
            XCTAssertNotNil(window.toolbar, "Flat, turn \(turn): still installed")
            XCTAssertTrue(window.toolbar === installed, "Flat, turn \(turn): the same toolbar")
            XCTAssertEqual(toolbar.itemIdentifiersForTesting, [], "Flat, turn \(turn): no items")
        }
    }

    /// A reading of the strip taken before the toolbar laid it out gives a negative chrome and a spacer that pushes the
    /// tabs out of the toolbar for good: such a reading is refused.
    func testAStripNotYetRightOfTheSpacersViewerGivesNoChrome() {
        XCTAssertNil(SettingsToolbar.chrome(stripMinX: 0, viewerMinX: 92, viewerWidth: 493))
        XCTAssertEqual(SettingsToolbar.chrome(stripMinX: 585, viewerMinX: 92, viewerWidth: 489), 96)
        XCTAssertNil(SettingsToolbar.chrome(stripMinX: .nan, viewerMinX: 92, viewerWidth: 489))
        XCTAssertNil(SettingsToolbar.chrome(stripMinX: 585, viewerMinX: .infinity, viewerWidth: 489))
        XCTAssertNil(SettingsToolbar.chrome(stripMinX: 585, viewerMinX: 92, viewerWidth: .nan))
    }

    /// The window's frame stays the same across look flips: the frame after each of eight flips is the first one.
    func testTheSettingsWindowKeepsItsFrameAcrossEightLookFlips() throws {
        let before = AppSettings.barAppearance
        let controller = SettingsWindow(host: .shared, fullDiskAccessProbe: { .denied })
        controller.show(page: .general)
        defer {
            AppSettings.barAppearance = before
            NSApp.windows.filter { $0.frameAutosaveName == "HelmSettingsWindow.v4" }.forEach { $0.orderOut(nil) }
        }
        func spin() { for _ in 0..<5 { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } }
        spin()
        let window = try XCTUnwrap(NSApp.windows.first { $0.frameAutosaveName == "HelmSettingsWindow.v4" })
        let first = window.frame
        for turn in 0..<8 {
            AppSettings.barAppearance = turn % 2 == 0 ? .flat : .liquidGlass
            spin()
            XCTAssertEqual(window.frame, first, "flip \(turn) to \(AppSettings.barAppearance)")
        }
    }

    func testALateCallOfAnOldRowTouchesNothingOfTheNewOne() {
        let toolbar = SettingsToolbar()
        toolbar.attach(to: window())
        let old = UUID(), new = UUID()
        var pressed: [String] = []
        toolbar.sink.declare(old, declaration(["a"]))
        toolbar.sink.declare(new, declaration(["a", "b"]) { pressed.append($0) })
        toolbar.sink.place(new, CGRect(x: 300, y: 12, width: 200, height: 36))
        // The old row, rebuilt by a change of language, speaks late: each kind of call.
        toolbar.sink.place(old, nil)
        toolbar.sink.declare(old, declaration(["z"]) { _ in XCTFail("the old row's press") })
        toolbar.sink.release(old)
        let strip = toolbar.stripForTesting
        XCTAssertEqual(strip.segmentCountForTesting, 2)
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, [SettingsToolbar.leadID, SettingsToolbar.tabsID])
        strip.onPick(1)
        XCTAssertEqual(pressed, ["b"])
        toolbar.sink.release(new)
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, [])
    }

    func testASegmentWithADotIsWiderByTheDotAndItsGapAndTheDotsDimWithTheControl() {
        let plain = HelmTabsMetrics.widths(tabs(["a", "b"]), .text)
        let dotted = HelmTabsMetrics.widths(tabs(["a", "b"], attention: "b"), .text)
        XCTAssertEqual(dotted[0], plain[0])
        XCTAssertEqual(dotted[1] - plain[1], HelmTabsMetrics.dot + HelmTabsMetrics.dotGap)
        let toolbar = SettingsToolbar()
        toolbar.attach(to: window())
        let off = HelmTabsDeclaration(tabs: tabs(["a", "b"], attention: "b"), selected: "a", enabled: false,
                                      style: .text, increasedContrast: false, select: { _ in })
        toolbar.sink.declare(UUID(), off)
        let total = HelmTabsMetrics.total(tabs(["a", "b"], attention: "b"), .text)
        XCTAssertEqual(toolbar.stripForTesting.widthForTesting, total)
        XCTAssertEqual(total, dotted.reduce(0, +) + 2 * HelmTabsMetrics.trackInset)
        XCTAssertLessThan(toolbar.stripForTesting.dotAlphaForTesting(1), 1)
    }

    /// The Glass strip is no wider than the Flat one: its total is `plate + tabs + gaps + plate` of `HelmTabNumbers`
    /// (the Flat strip's sum, to within each word's rounding), in every style, with and without a dot.
    func testTheStripIsTheFlatSumOfHelmTabNumbersInEveryStyle() {
        for style in [HeaderTabLabels.text, .icons, .iconsAndText] {
            for attention in [nil, "c"] {
                let list = tabs(["a", "b", "c"], attention: attention)
                let tabWidths = HelmTabsMetrics.tabWidths(list, style)
                let dots = attention == nil ? 0 : HelmTabsMetrics.dot + HelmTabsMetrics.dotGap
                let body: CGFloat
                switch style {
                case .text: body = list.map { HelmTabsMetrics.word($0) + 18 }.reduce(0, +) + dots
                case .icons: body = 3 * (20 + 18)
                case .iconsAndText: body = list.map { HelmTabsMetrics.word($0) + 16 + 6 + 18 }.reduce(0, +) + dots
                }
                XCTAssertEqual(tabWidths.reduce(0, +), body, "\(style) \(String(describing: attention))")
                XCTAssertEqual(HelmTabsMetrics.total(list, style), 4 + body + 2 * 5 + 4, "\(style) \(String(describing: attention))")
            }
        }
        XCTAssertEqual(HelmTabsMetrics.height, 36)
    }

    /// The macOS 26 width formula and the current toolbar still share the same outer track budget.
    func testTheTrackBudgetStillMatchesTheMacOS26WidthFormulaInEveryStyle() {
        XCTAssertEqual(HelmTabsMetrics.trackInset, 9)
        for style in [HeaderTabLabels.text, .icons, .iconsAndText] {
            let toolbar = SettingsToolbar()
            toolbar.attach(to: window())
            let declaration = HelmTabsDeclaration(tabs: tabs(["a", "b", "c"], attention: "c"), selected: "a", enabled: true,
                                                  style: style, increasedContrast: false, select: { _ in })
            toolbar.sink.declare(UUID(), declaration)
            XCTAssertEqual(toolbar.stripForTesting.widthForTesting,
                           HelmTabsMetrics.widths(declaration.tabs, style).reduce(0, +) + 18, "\(style)")
            XCTAssertEqual(toolbar.stripForTesting.widthForTesting,
                           HelmTabsMetrics.total(declaration.tabs, style), "\(style)")
        }
    }

    /// Flat to Liquid Glass with the settings window open brings the page tabs back into the toolbar. Driven through
    /// the real row (`helmCardHeader`, its `HelmTabsRelay`) in a hosting view with the toolbar's own sink and the look
    /// read the way the pane reads it (`helmTracksBarAppearance`): the relay is dismantled under Flat and releases the
    /// row's token, and the same row mounts it again under Glass.
    func testTheTabsComeBackWhenTheLookGoesGlassFlatGlassOnTheSameOpenWindow() {
        let look = Locked(HelmBarAppearance.liquidGlass)
        let toolbar = SettingsToolbar()
        // The toolbar's own sink behind a recorder: which token each call came under, and where the slot was said to be.
        var declared: [UUID] = []
        var placed: [(owner: UUID, rect: CGRect?)] = []
        let real = toolbar.sink
        let spy = HelmTabsSink(
            declare: { owner, declaration in
                if declaration != nil { declared.append(owner) }
                real.declare(owner, declaration)
            },
            place: { owner, rect in placed.append((owner, rect)); real.place(owner, rect) },
            release: { real.release($0) })
        let page = Color.clear
            .helmHeaderContent(HelmHeaderContent(tabs: tabs(["a", "b"]), selectedTab: .constant("a")))
            .helmCardHeader(symbol: "gearshape", tint: .blue, title: "Page", status: nil)
            .environment(\.helmHeaderInCard, true)
            .environment(\.helmTabsSink, spy)
            .helmTracksBarAppearance { look.value }
        let mount = MountedRender(page, width: 900, height: 400, appearance: .aqua)
        defer { mount.drop() }
        guard let window = mount.window else { return XCTFail("no window") }
        toolbar.attach(to: window)
        let strip = toolbar.stripForTesting

        mount.settle()
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, [SettingsToolbar.leadID, SettingsToolbar.tabsID], "precondition: under Glass the row's tabs reach the toolbar")
        XCTAssertEqual(strip.segmentCountForTesting, 2, "precondition: the page's two tabs are in the strip")

        look.value = .flat
        NotificationCenter.default.post(name: .helmBarAppearanceChanged, object: nil)
        mount.settle()
        XCTAssertNotNil(window.toolbar, "precondition: Flat keeps the toolbar installed")
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, [], "precondition: the relay's release took the tabs out under Flat")

        look.value = .liquidGlass
        NotificationCenter.default.post(name: .helmBarAppearanceChanged, object: nil)
        mount.settle()
        XCTAssertTrue(toolbar.isInstalledForTesting)
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, [SettingsToolbar.leadID, SettingsToolbar.tabsID],
                       "DEFECT: Glass after Flat leaves the tabs out: the row's token was retired by the Flat release and the remounted relay is refused")
        XCTAssertEqual(strip.segmentCountForTesting, 2, "the page's tabs are back in the strip")
        // The strip can be lined up with the row's placeholder only if the slot is said by the owner that declares:
        // another owner's `place` is parked as an arrival and never reaches the spacer. (The strip's own x is not read:
        // an offscreen window's toolbar does not lay out.)
        guard let owner = declared.last, let slot = placed.last(where: { $0.rect != nil }) else {
            return XCTFail("the row declared nothing or placed nothing after the return to Glass")
        }
        XCTAssertEqual(slot.owner, owner, "the placeholder is placed under the token that declares the tabs")
    }

    func testTheSpacerPutsTheStripsEdgeAtTheWantedOneWhateverItHadBefore() {
        XCTAssertEqual(SettingsToolbar.spacerWidth(chrome: 96, wantedMinX: 300), 204)
        XCTAssertEqual(SettingsToolbar.spacerWidth(chrome: 96, wantedMinX: 50), 0)
        XCTAssertEqual(SettingsToolbar.spacerWidth(chrome: .nan, wantedMinX: 50), 0)
    }

    func testTabsLeaveTheNativeToolbarInACompactHeaderAndReturnAfterWidening() {
        let toolbar = SettingsToolbar()
        let width = HeaderWidth()
        width.selected = "2"
        let titles = ["The first long tab name", "The second long tab name", "The third long tab name"]
        let tabs = titles.enumerated().map { HelmHeaderTab(id: String($0.offset), title: $0.element, symbol: "circle") }
        let page = ResizableHeader(width: width, tabs: tabs)
            .environment(\.helmBarAppearance, .liquidGlass)
            .environment(\.helmTabsSink, toolbar.sink)
        let mount = MountedRender(page, width: 900, height: 400, appearance: .aqua)
        defer { mount.drop() }
        guard let window = mount.window else { return XCTFail("no window") }
        toolbar.attach(to: window)

        let inlineItems = [SettingsToolbar.leadID, SettingsToolbar.tabsID]
        mount.settle()
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, inlineItems)
        XCTAssertEqual(toolbar.stripForTesting.selectedSegmentForTesting, 2)

        width.value = 270
        mount.settle()
        XCTAssertTrue(toolbar.isInstalledForTesting)
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, [], "A compact tab menu must not leave a second, clipped tab strip in the toolbar")
        guard let root = window.contentView, let button = root.everyView(ofType: NSPopUpButton.self).first,
              let menu = button.menu else {
            return XCTFail("A compact header must provide a selectable tab menu")
        }
        XCTAssertEqual(button.itemTitles, titles)
        XCTAssertEqual(button.indexOfSelectedItem, 2, "the compact menu starts on the non-first tab from the strip")
        // The 270 pt pane is centred in the 900 pt host. The right inset of the
        // toolbar is 10 pt; the native picker must also leave room for its capsule padding.
        let pickerBounds = button.convert(button.bounds, to: root)
        let paneRight = (root.bounds.width + width.value) / 2
        XCTAssertLessThanOrEqual(pickerBounds.maxX, paneRight - 18,
                                 "The native picker must not overflow the right padding of its compact capsule")
        menu.performActionForItem(at: 1)
        mount.settle()
        XCTAssertEqual(width.selected, "1")
        XCTAssertEqual(button.indexOfSelectedItem, 1)

        width.value = 860
        mount.settle()
        XCTAssertEqual(toolbar.itemIdentifiersForTesting, inlineItems)
        XCTAssertTrue(root.everyView(ofType: NSPopUpButton.self).isEmpty, "the expanded strip replaces the compact menu")
        XCTAssertEqual(toolbar.stripForTesting.segmentCountForTesting, 3)
        XCTAssertEqual(toolbar.stripForTesting.selectedSegmentForTesting, 1)
    }

    private final class HeaderWidth: ObservableObject {
        @Published var value: CGFloat = 860
        @Published var selected = "0"
        @Published var labels = HeaderTabLabels.text
    }

    private struct ResizableHeader: View {
        @ObservedObject var width: HeaderWidth
        let tabs: [HelmHeaderTab]

        var body: some View {
            Color.clear
                .helmHeaderContent(HelmHeaderContent(tabs: tabs, selectedTab: $width.selected))
                .helmCardHeader(symbol: "gearshape", tint: .blue, title: "Settings", status: nil)
                .environment(\.helmHeaderInCard, true)
                .environment(\.helmHeaderChoices, HelmHeaderChoices(pageBar: .moduleName, tabLabels: width.labels))
                .frame(width: width.value)
        }
    }

    func testTheWindowsButtonsStandAtOnePlaceWhateverTheToolbar() {
        let flat = CGRect(x: 13, y: 6, width: 52, height: 16)
        let shift = ShellGeometry.toolbarShift
        let worn = flat.offsetBy(dx: shift.width, dy: shift.height)
        for rail in [false, true] {
            let a = ShellWindowButtons.placed(home: flat, rail: rail)
            let b = ShellWindowButtons.placed(home: worn, rail: rail, toolbar: true)
            XCTAssertEqual(flat.offsetBy(dx: a!.offset.width, dy: a!.offset.height),
                           worn.offsetBy(dx: b!.offset.width, dy: b!.offset.height), "rail \(rail)")
            XCTAssertEqual(a?.capsule, b?.capsule)
        }
    }

    /// The three buttons stand at one place with the toolbar worn across look flips. Driven through the real owner of
    /// the buttons on an offscreen window, as `ShellContentView` holds it: the close button's origin after each flip,
    /// against where it stood before.
    func testTheButtonsStandWhereTheyStoodAfterEveryFlipOfTheLook() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 900, height: 400))
        window.contentView = content
        let buttons = ShellWindowButtons()
        content.addSubview(buttons.capsule)
        buttons.attach(to: window)
        let before = AppSettings.barAppearance
        defer { AppSettings.barAppearance = before }
        let toolbar = SettingsToolbar()
        toolbar.attach(to: window)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        func flip(to new: HelmBarAppearance) {
            AppSettings.barAppearance = new
            buttons.place(rail: false)
        }
        buttons.place(rail: false)
        let flat = close.frame.origin
        flip(to: .liquidGlass)
        let glass = close.frame.origin
        flip(to: .flat)
        XCTAssertEqual(close.frame.origin.x, flat.x, accuracy: 0.5, "Flat after Glass: x (Glass stood at \(glass))")
        XCTAssertEqual(close.frame.origin.y, flat.y, accuracy: 0.5, "Flat after Glass: y (Glass stood at \(glass))")
        flip(to: .liquidGlass)
        XCTAssertEqual(close.frame.origin.x, glass.x, accuracy: 0.5, "Glass after Flat: x")
        XCTAssertEqual(close.frame.origin.y, glass.y, accuracy: 0.5, "Glass after Flat: y")
    }

    /// Every item put in again gets a new viewer, so observers of the old ones must not be kept. After declare and
    /// release cycles in a shown window only the current viewers (the strip's and the spacer's) are watched.
    func testTheWatchedViewersAreBoundedAcrossTheItemsComingAndGoing() async {
        let window = window()
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        let toolbar = SettingsToolbar()
        toolbar.attach(to: window)
        let slot = CGRect(x: 300, y: 12, width: 200, height: 36)
        for _ in 0..<6 {
            let owner = UUID()
            toolbar.sink.declare(owner, declaration(["a", "b", "c"]))
            toolbar.sink.place(owner, slot)
            // No condition says the strip is in the window; the precondition after the loop is the control.
            for _ in 0..<10 {
                await grace(0.05)
                window.layoutIfNeeded()
            }
            // The row says its place again once the strip is in the window, as the live page does.
            toolbar.sink.place(owner, slot)
            toolbar.sink.release(owner)
        }
        XCTAssertLessThanOrEqual(toolbar.watchedCountForTesting, 2)
        XCTAssertGreaterThan(toolbar.watchedCountForTesting, 0, "precondition: the viewers were watched at all")
    }
}
