import SwiftUI

extension View {
    /// **The header row in the card, over this page.** One row for every page of the settings window, drawn
    /// at the root of the detail pane so it keeps its identity across a page switch: the page's name and
    /// status on the left, on the right what the page declared through `helmHeaderContent` — tabs, actions,
    /// search (`HelmHeaderContentKey`). The page scrolls under it, as it does under `helmPageHeader`, and
    /// the pane reserves the row's height as a top inset.
    ///
    /// The declaration is read with `overlayPreferenceValue`: the value carries closures cut from the page's
    /// state at its last body, and a copy kept in `@State` behind an `==` would hold the old ones
    /// (`LogView`'s Copy captures `page.lines`).
    ///
    /// The empty part of the row drags the window, since there is no title bar under it.
    ///
    /// **The row has no right-click menu of its own**: it lies in the window's title bar zone, where a SwiftUI
    /// `.contextMenu` is never reached; the window pops one up (`HeaderBarMenu`) over the band
    /// `HelmCardHeaderBand.height` names.
    public func helmCardHeader(symbol: String, tint: Color, title: String, status: HelmHeaderStatus?) -> some View {
        modifier(CardHeader(symbol: symbol, tint: tint, title: title, status: status))
    }
}

/// The header row's height, for the window that decides which presses are the row's.
@MainActor public enum HelmCardHeaderBand {
    public static let height = CardHeader.height
}

private struct CardHeader: ViewModifier {
    let symbol: String
    let tint: Color
    let title: String
    let status: HelmHeaderStatus?

    @State private var scrolled = false
    @State private var standsOnStillContent = false
    @Environment(\.helmWindowAppearsActive) private var windowAppearsActive

    /// The Kit's 36 pt controls (`HelmHeaderActions.side`) with `HelmSpace.s4` above and below (`HelmPageHeader`).
    static let height = HelmSpace.s4 * 2 + HelmHeaderActions.side
    /// The Kit's `Toolbar` (Figma 309:216): the plate 14 from the card's left edge, the controls 10 from its right.
    static let leadingInset = CGFloat(14)
    static let trailingInset = CGFloat(10)

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(HelmPageScrolledKey.self) { scrolled = $0 }
            .onPreferenceChange(HelmPageStandsOnStillContentKey.self) { standsOnStillContent = $0 }
            .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: Self.height) }
            .overlayPreferenceValue(HelmHeaderContentKey.self, alignment: .top) { controls in
                HelmPageHeader(symbol: symbol, tint: tint, title: title, bleeds: true,
                               overContent: true, scrolled: scrolled,
                               standsOnStillContent: standsOnStillContent, status: status,
                               dimmed: !windowAppearsActive, leadingInset: Self.leadingInset,
                               trailingInset: Self.trailingInset) {
                    HelmHeaderControls(content: controls, page: title)
                }
                .frame(height: Self.height)
                .traceTabGeometry("card")
                .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
            }
            // The card header fills the detail host, so this origin is also the host's pixel origin.
            .coordinateSpace(.named(CardHeaderSpace.pane))
    }
}

private enum CardHeaderSpace: Hashable { case pane }

/// Tabs, then actions and search, in that order; each only where the page declared it. The tabs are the row's
/// own part (`HeaderRole.tabs`, placed by `HeaderRowLayout`), the actions and the search two runs on the right, which the
/// layout packs `HelmHeaderActions.gap` apart.
private struct HelmHeaderControls: View {
    let content: HelmHeaderContent?
    /// The page's name: the search slot's identity, so what it holds open does not leak to the next page. Never the tabs'.
    let page: String
    var body: some View {
        if let content {
            if !content.tabs.isEmpty, let selected = content.selectedTab {
                AdaptiveHeaderTabs(content: content, selected: selected)
            }
            if !content.actions.isEmpty {
                HelmHeaderActions(actions: content.actions)
            }
            if let search = content.search {
                HelmHeaderSearch(search: search).id(page)
            }
        }
    }
}

private struct AdaptiveHeaderTabs: View {
    let content: HelmHeaderContent
    let selected: Binding<String>

    @Environment(\.helmTabsSink) private var sink
    @Environment(\.helmBarAppearance) private var look
    @Environment(\.helmHeaderInCard) private var inCard
    @Environment(\.displayScale) private var displayScale
    @Environment(\.layoutDirection) private var direction
    @Environment(\.helmHeaderChoices) private var choices
    @Environment(\.helmTraits) private var traits
    @State private var owner = UUID()

    var body: some View {
        let width = HelmTabsMetrics.total(content.tabs, choices.tabLabels)
        let target = look == .liquidGlass ? sink.map { HelmTabsTarget(owner: owner, sink: $0) } : nil
        GeometryReader { proxy in
            let expanded = proxy.size.width >= width
            ZStack(alignment: .leading) {
                if !expanded {
                    HelmHeaderTabMenu(width: proxy.size.width, tabs: content.tabs,
                                      selection: selected, enabled: content.tabsEnabled)
                        .traceTabGeometry("menu", look: look, labels: choices.tabLabels)
                } else if let target {
                    HelmTabsSlot(target: target, tabs: content.tabs, style: choices.tabLabels)
                        .traceTabGeometry("glass-slot", look: look, labels: choices.tabLabels)
                } else {
                    let centre = inCard && look == .flat ? proxy.frame(in: .named(CardHeaderSpace.pane)).midX : nil
                    HelmHeaderTabs(tabs: content.tabs, selection: selected, enabled: content.tabsEnabled)
                        .modifier(FlatTabPaintPhase(centre: centre, scale: displayScale, direction: direction))
                        .traceTabGeometry("strip", look: look, labels: choices.tabLabels)
                        // The drawn strip can be narrower than the measured slot. Centre its capsule, not its leading edge.
                        .frame(width: inCard ? proxy.size.width : nil)
                }
                if let target {
                    // A compact menu clears the toolbar without retiring the owner that will restore the strip.
                    HelmTabsRelay(target: target, content: expanded ? content : nil, style: choices.tabLabels,
                                  increasedContrast: traits.increasedContrast)
                        .frame(width: 0, height: 0)
                }
            }
        }
        .onChange(of: look) { _, now in if now != .liquidGlass { owner = UUID() } }
        .layoutValue(key: HeaderRoleKey.self, value: .tabs)
        .layoutValue(key: HeaderTabLayout.self, value: .init(strip: width,
                                                           menu: HelmHeaderTabMenu.preferredWidth(for: content.tabs)))
    }
}

/// SwiftUI snaps the strip's paint to pixels in the detail host, not in the window. Restore the slot's
/// exact centre after that snap using the drawn strip's width. Leave layout and fit in points.
private struct FlatTabPaintPhase: GeometryEffect {
    let centre: CGFloat?
    let scale: CGFloat
    let direction: LayoutDirection

    func effectValue(size: CGSize) -> ProjectionTransform {
        guard let centre, scale > 0 else { return .init(.identity) }
        let origin = centre - size.width / 2
        let phase = origin - (origin * scale).rounded() / scale
        // SwiftUI mirrors the transform, but the snap above uses a physical left edge.
        return .init(.init(translationX: direction == .rightToLeft ? -phase : phase, y: 0))
    }
}

/// What a part of the header row is, for `HeaderRowLayout`. A part that says nothing is a run on the right.
enum HeaderRole { case name, tabs, run, search }

struct HeaderRoleKey: LayoutValueKey {
    static let defaultValue = HeaderRole.run
}

private struct HeaderTabLayout: LayoutValueKey {
    let strip: CGFloat
    let menu: CGFloat
    static let defaultValue: Self? = nil
}

enum HeaderSearchMode { case button, automatic, editing }

struct HeaderSearchModeKey: LayoutValueKey {
    static let defaultValue: HeaderSearchMode? = nil
}

/// The name, the tabs and the trailing runs (actions, then search). `shift` corrects for unequal row insets.
/// In Settings the strip must fit at the card's centre; standalone rows can shift the strip to fit.
/// The runs reserve space for hidden actions.
/// See Architecture/ThePageHeader.md § The row's geometry.
struct HeaderRowLayout: Layout {
    let shift: CGFloat
    let requiresCenteredTabs: Bool
    static let nameGap = CGFloat(36)

    private struct Parts {
        let name: CGSize
        let tabs: HeaderTabLayout?
        let actions: [CGSize]
        let search: HeaderSearchMode?
    }

    private func parts(_ subviews: Subviews) -> Parts {
        func size(_ role: HeaderRole) -> [CGSize] {
            subviews.filter { $0[HeaderRoleKey.self] == role }.map { $0.sizeThatFits(.unspecified) }
        }
        let tabs = subviews.first { $0[HeaderRoleKey.self] == .tabs }?[HeaderTabLayout.self]
        let search = subviews.first { $0[HeaderRoleKey.self] == .search }?[HeaderSearchModeKey.self]
        return Parts(name: size(.name).first ?? .zero, tabs: tabs, actions: size(.run), search: search)
    }

    /// The runs packed against the right edge, each `gap` from the next: their total width.
    private func runWidth(_ runs: [CGSize]) -> CGFloat {
        runs.reduce(0) { $0 + $1.width } + HelmHeaderActions.gap * CGFloat(max(0, runs.count - 1))
    }

    private func fit(_ parts: Parts, in width: CGFloat?) -> (tabs: CGFloat, tabsX: CGFloat, search: CGFloat, runs: CGFloat) {
        let gap = HelmHeaderActions.gap
        let tabs = parts.tabs?.strip ?? 0
        let actions = runWidth(parts.actions)
        let searchGap = parts.search != nil && actions > 0 ? gap : 0
        let tabsGap = tabs > 0 && (actions > 0 || parts.search != nil) ? gap : 0
        let earliest = parts.name.width + Self.nameGap
        let occupied = earliest + tabsGap + actions + searchGap
        let available = width.map { $0 - occupied } ?? .infinity
        // The slot distinguishes menu from strip by width. Even for a group with
        // short labels, the compact proposal must be strictly below strip width.
        let compactTabs = min(parts.tabs?.menu ?? 0, max(0, tabs - 1))
        let search: CGFloat
        switch parts.search {
        case nil: search = 0
        case .button: search = HelmHeaderActions.side
        case .automatic: search = available - compactTabs >= HelmHeaderSearch.width ? HelmHeaderSearch.width : HelmHeaderActions.side
        case .editing: search = min(HelmHeaderSearch.width, max(HelmHeaderSearch.minimumEditorWidth, available - compactTabs))
        }
        let menuFloor = min(compactTabs, HelmHeaderTabMenu.minimumWidth)
        let fittedMenu = min(compactTabs, max(menuFloor, available - search))
        let runs = actions + searchGap + search
        let end = (width ?? .infinity) - runs - tabsGap
        let centre = width.map { $0 / 2 + shift }
        let stripFits: Bool
        if requiresCenteredTabs, let centre {
            stripFits = centre - tabs / 2 >= earliest && centre + tabs / 2 <= end
        } else {
            stripFits = available >= tabs + search
        }
        let tabWidth = stripFits ? tabs : fittedMenu
        let latest = end - tabWidth
        let centred = centre.map { $0 - tabWidth / 2 } ?? earliest
        return (tabWidth, max(earliest, min(centred, latest)), search, runs)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let p = parts(subviews)
        let widths = fit(p, in: proposal.width)
        let strip = widths.tabs + (widths.tabs > 0 && widths.runs > 0 ? HelmHeaderActions.gap : 0)
        let beside = strip + widths.runs
        let least = p.name.width + (beside > 0 ? Self.nameGap : 0) + beside
        let height = ([p.name.height, p.tabs == nil ? 0 : HelmTabsMetrics.height,
                       p.search == nil ? 0 : HelmHeaderActions.side] + p.actions.map(\.height)).max() ?? 0
        return CGSize(width: proposal.width.map { max($0, least) } ?? least, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = fit(parts(subviews), in: bounds.width)
        let anchor = UnitPoint.leading
        func put(_ subview: LayoutSubview, _ x: CGFloat) {
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: anchor, proposal: .unspecified)
        }
        var right = bounds.maxX
        if let search = subviews.first(where: { $0[HeaderRoleKey.self] == .search }) {
            right -= widths.search
            search.place(at: CGPoint(x: right, y: bounds.midY), anchor: anchor,
                         proposal: ProposedViewSize(width: widths.search, height: HelmHeaderActions.side))
            right -= HelmHeaderActions.gap
        }
        for subview in subviews.reversed() where subview[HeaderRoleKey.self] == .run {
            right -= subview.sizeThatFits(.unspecified).width
            put(subview, right)
            right -= HelmHeaderActions.gap
        }
        for subview in subviews where subview[HeaderRoleKey.self] == .name { put(subview, bounds.minX) }
        guard let tabs = subviews.first(where: { $0[HeaderRoleKey.self] == .tabs }) else { return }
        tabs.place(at: CGPoint(x: bounds.minX + widths.tabsX, y: bounds.midY), anchor: anchor,
                   proposal: ProposedViewSize(width: widths.tabs, height: HelmTabsMetrics.height))
    }
}
