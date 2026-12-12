import AppKit
import SwiftUI

/// **The numbers of a tab, which the Flat strip draws and the toolbar's strip is measured from** (`HelmTabsMetrics`):
/// one name each, so the two cannot drift. The look's own: padding either side of a segment, the gap before a dot and
/// between a glyph and its word, the plate round the tabs and the gap between two, the type sizes, a glyph-only tab's
/// width, the dot, and the dimming of a disabled strip.
public enum HelmTabNumbers {
    static let segmentPadding = CGFloat(9)
    /// The plate's padding round the tabs and the gap between two tabs (the Kit's Segmented tabs, Figma 8:91): the
    /// Flat strip is `plate + tabs + gaps + plate` and the toolbar's strip is cut from the same sum.
    public static let plate = CGFloat(4)
    public static let gap = CGFloat(5)
    static let dotGap = CGFloat(5)
    static let glyphGap = CGFloat(6)
    public static let wordSize = CGFloat(13)
    public static let iconSize = CGFloat(15)
    static let iconWidth = CGFloat(20)
    static let dot = CGFloat(6)
    public static let dimmed = 0.4
}

/// **The expanded strip:** the page's full tab labels, a glyph or both
/// (`HeaderTabLabels`, `HelmHeaderChoices`).
///
/// Under `.flat` a plate of `HelmSurface.barPlate` holds the tabs and the pick is `HelmSurface.barPick`. Under
/// `.liquidGlass` this strip is one `GlassEffectContainer` with a glass capsule for the track and one for the pick,
/// tinted as the system's toolbar control draws it. The settings window shows a real toolbar item instead, so this
/// glass strip is for a view with no `helmTabsSink` (Architecture/ThePageHeader.md § Glass tabs). The pick slides to
/// a pressed tab only where `HelmMotion.moves` says so; a tab the page selects itself moves it without travel. The
/// page's selection is written outside the animation, so the page below is not swapped inside it.
public struct HelmHeaderTabs: View {
    let tabs: [HelmHeaderTab]
    let selection: Binding<String>
    let enabled: Bool

    /// What the pick is under, which is `selection` followed one step behind a press.
    @State private var shown: String
    @Namespace private var space
    @Environment(\.helmBarAppearance) private var appearance
    @Environment(\.helmTraits) private var traits
    /// How a tab is labelled (`HelmHeaderChoices`), read from the environment and never made an identity, so a
    /// change of label keeps the pick where it is and sliding.
    @Environment(\.helmHeaderChoices) private var choices

    public init(tabs: [HelmHeaderTab], selection: Binding<String>, enabled: Bool) {
        self.tabs = tabs
        self.selection = selection
        self.enabled = enabled
        _shown = State(initialValue: selection.wrappedValue)
    }

    /// The Kit's Segmented tabs (Figma 8:91): a 36 pt strip, `HelmTabNumbers.plate` inside it a pill of 28 (radius 14, a
    /// capsule), 9 pt either side of a word, `HelmTabNumbers.gap` between two tabs. The same numbers under both looks.
    private static let pill = HelmHeaderActions.side - 2 * HelmTabNumbers.plate

    public var body: some View {
        group
            .opacity(enabled ? 1 : HelmTabNumbers.dimmed)
            .disabled(!enabled)
            .onChange(of: selection.wrappedValue) { _, now in shown = now }
            .accessibilityElement(children: .contain)
    }

    private var group: some View {
        strip.padding(HelmTabNumbers.plate).helmBarCapsule(appearance, spacing: 0)
    }

    private var strip: some View {
        HStack(spacing: HelmTabNumbers.gap) {
            ForEach(tabs, id: \.id) { tab in
                Button { press(tab) } label: { label(tab) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.title)
                    .accessibilityValue(tab.attentionNote ?? "")
                    .accessibilityAddTraits(tab.id == shown ? .isSelected : [])
            }
        }
    }

    private func label(_ tab: HelmHeaderTab) -> some View {
        let style = choices.tabLabels
        let ink = tab.id == shown ? Color(nsColor: .labelColor) : Color(nsColor: .secondaryLabelColor)
        return HStack(spacing: HelmTabNumbers.dotGap) {
            switch style {
            case .text:
                word(tab, ink)
                dot(tab)
            case .icons:
                // The Kit's glyph: SF Symbol, Regular, 15. The dot sits on the glyph, since there is no word
                // to stand beside; the word is the tooltip and, as ever, the accessibility label.
                Image(systemName: tab.symbol).font(.system(size: HelmTabNumbers.iconSize)).foregroundStyle(ink)
                    .frame(width: HelmTabNumbers.iconWidth)
                    .overlay(alignment: .topTrailing) { dot(tab).offset(x: 3, y: -1) }
                    .help(tab.title)
            case .iconsAndText:
                HStack(spacing: HelmTabNumbers.glyphGap) {
                    Image(systemName: tab.symbol).font(.system(size: HelmTabNumbers.wordSize)).foregroundStyle(ink)
                    word(tab, ink)
                }
                dot(tab)
            }
        }
        .padding(.horizontal, HelmTabNumbers.segmentPadding)
        .frame(height: Self.pill)
        .background {
            if tab.id == shown {
                switch appearance {
                case .flat:
                    Capsule().fill(HelmSurface.barPick).matchedGeometryEffect(id: "pick", in: space)
                case .liquidGlass:
                    Capsule().fill(.clear)
                        .glassEffect(.regular.tint(Color(nsColor: .labelColor).opacity(0.14)).interactive(), in: Capsule())
                        .glassEffectID("pick", in: space)
                }
            }
        }
        .contentShape(Capsule())
    }

    /// The expanded strip keeps each tab's whole word. The selected tab
    /// reads by its ink as well as by its pick, (`.labelColor` over `.secondaryLabelColor`); the Kit's one weight,
    /// Regular, for every state, so a pick does not change a width.
    private func word(_ tab: HelmHeaderTab, _ ink: Color) -> some View {
        Text(tab.title).font(.system(size: HelmTabNumbers.wordSize)).lineLimit(1).fixedSize().foregroundStyle(ink)
    }

    @ViewBuilder
    private func dot(_ tab: HelmHeaderTab) -> some View {
        if tab.needsAttention {
            Circle().fill(HelmSignal.warning(increased: traits.increasedContrast)).frame(width: HelmTabNumbers.dot, height: HelmTabNumbers.dot).accessibilityHidden(true)
        }
    }

    private func press(_ tab: HelmHeaderTab) {
        if HelmMotion.moves(reduceMotion: traits.reducedMotion) {
            withAnimation(HelmMotion.interface) { shown = tab.id }
        } else {
            shown = tab.id
        }
        selection.wrappedValue = tab.id
    }
}

/// The same selection in a native menu when there is no room for the whole strip.
struct HelmHeaderTabMenu: View {
    /// The 36 pt control plus the same inset used at either end of the tab pills.
    static let minimumWidth = HelmHeaderActions.side + 2 * HelmTabNumbers.segmentPadding
    /// The borderless pop-up's intrinsic width less its title at the tab font:
    /// about 20 pt on macOS, rounded up to allow for the system arrows.
    private static let chromeWidth: CGFloat = 22

    static func preferredWidth(for tabs: [HelmHeaderTab]) -> CGFloat {
        let label = tabs.map {
            HelmTabsMetrics.word($0) + ($0.needsAttention ? HelmPickerWidth.symbolCost : 0)
        }.max() ?? 0
        return max(minimumWidth, label + chromeWidth + 2 * HelmTabNumbers.segmentPadding)
    }

    let width: CGFloat
    let tabs: [HelmHeaderTab]
    let selection: Binding<String>
    let enabled: Bool

    @Environment(\.helmBarAppearance) private var appearance

    var body: some View {
        TabPopUp(tabs: tabs, selection: selection, enabled: enabled)
            .padding(.horizontal, HelmTabNumbers.segmentPadding)
            .frame(width: width, height: HelmHeaderActions.side)
            .helmBarCapsule(appearance)
    }
}

/// Use the AppKit pop-up directly. On macOS the SwiftUI menu bridge can
/// expand a toggle into multiple rows instead of one checked item per tab.
private struct TabPopUp: NSViewRepresentable {
    let tabs: [HelmHeaderTab]
    let selection: Binding<String>
    let enabled: Bool

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.isBordered = false
        button.font = .systemFont(ofSize: HelmTabNumbers.wordSize)
        button.cell?.lineBreakMode = .byTruncatingTail
        button.autoenablesItems = false
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        return button
    }

    // AppKit's intrinsic width describes the whole selected label. The header
    // allocates the actual width; the native view must not draw over the insets.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? nsView.intrinsicContentSize.width, height: HelmHeaderActions.side)
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        let coordinator = context.coordinator
        coordinator.selection = selection
        let options = tabs.map { tab in
            Option(id: tab.id, title: tab.title, attention: tab.needsAttention, note: tab.attentionNote)
        }
        if coordinator.options != options {
            coordinator.options = options
            button.removeAllItems()
            // Let the pop-up configure its selection actions. Insert stable IDs first:
            // AppKit de-duplicates titles, but two localized labels need not be unique.
            button.addItems(withTitles: options.map(\.id))
            for (item, option) in zip(button.itemArray, options) {
                item.title = option.title
                item.representedObject = option.id
                item.toolTip = option.note
                if option.attention {
                    item.image = NSImage(systemSymbolName: "exclamationmark.circle", accessibilityDescription: option.note)
                }
            }
        }
        let index = options.firstIndex { $0.id == selection.wrappedValue } ?? 0
        if options.indices.contains(index) {
            button.selectItem(at: index)
            button.toolTip = options[index].note ?? options[index].title
            button.setAccessibilityHelp(options[index].note)
        }
        button.isEnabled = enabled
    }

    func makeCoordinator() -> Coordinator { Coordinator(selection: selection) }

    struct Option: Equatable {
        let id: String
        let title: String
        let attention: Bool
        let note: String?
    }

    @MainActor final class Coordinator: NSObject {
        var options: [Option] = []
        var selection: Binding<String>

        init(selection: Binding<String>) { self.selection = selection }

        @objc func choose(_ button: NSPopUpButton) {
            guard button.isEnabled, let id = button.selectedItem?.representedObject as? String else { return }
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { selection.wrappedValue = id }
        }
    }
}
