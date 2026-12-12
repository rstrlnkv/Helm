import SwiftUI

/// **One row of the settings sidebar: the glyph, filled when the row is selected, and the name; in the
/// rail the glyph alone.** The name is the tooltip in both, for a name cut short in the column, and the
/// accessibility label.
///
/// **It dims in a window that is not the active one** (`\.helmWindowAppearsActive`): the glyph, the name
/// and the mark take `HelmText.inactiveOpacity`; the fill stays, as System Settings' sidebar keeps its
/// selection and greys it. The environment value is the window's own reading, so whoever hosts the row in
/// a hosting controller of its own sets it on that root (`SettingsWindow`'s `TellsWindowActivity`).
///
/// **The kit knows nothing of permissions.** A row that cannot act is handed a `Warning`: the mark's
/// tooltip and the sentence VoiceOver reads after the position. VoiceOver reads "n of m" from
/// `Position`, because a column of buttons is not a list and says no position by itself.
public struct HelmSidebarRow: View {

    /// The row's mark and what it says: `mark` is the tooltip and the mark's own label, `spoken` the note
    /// read after the row's position, which names no subject of its own.
    public struct Warning {
        public let mark: String
        let spoken: String

        public init(mark: String, spoken: String) {
            self.mark = mark
            self.spoken = spoken
        }
    }

    /// Where the row stands among the rows of the column, `index` from 1.
    public struct Position {
        let index: Int
        let count: Int

        public init(index: Int, count: Int) {
            self.index = index
            self.count = count
        }
    }

    /// The owner's measure for the row, which Helm's ladders have no rung within a point of.
    public static let height: CGFloat = 36
    private static let glyphSide: CGFloat = 16 * 1.3

    /// The side `HelmStatusDot` draws its dot at.
    private static let dotSide: CGFloat = 8

    private let title: String
    private let glyph: ShellGlyph
    private let selected: Bool
    private let collapsed: Bool
    private let warning: Warning?
    private let position: Position?
    private let cornerRadius: CGFloat
    private let railRowWidth: CGFloat?
    private let titleWidth: CGFloat?
    private let foldAmount: CGFloat
    private let action: () -> Void
    @State private var hover = false
    @Environment(\.helmWindowAppearsActive) private var active
    @Environment(\.helmTraits) private var traits
    @Environment(\.helmShownInteraction) private var shown

    public init(title: String, glyph: ShellGlyph, selected: Bool, collapsed: Bool,
                warning: Warning? = nil, position: Position? = nil, cornerRadius: CGFloat = 8,
                railRowWidth: CGFloat? = nil, titleWidth: CGFloat? = nil, foldAmount: CGFloat? = nil,
                action: @escaping () -> Void) {
        self.title = title
        self.glyph = glyph
        self.selected = selected
        self.collapsed = collapsed
        self.warning = warning
        self.position = position
        self.cornerRadius = cornerRadius
        self.railRowWidth = railRowWidth
        self.titleWidth = titleWidth
        self.foldAmount = foldAmount ?? (collapsed ? 1 : 0)
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            GeometryReader { geometry in
                let inset = Self.glyphInset(width: geometry.size.width, railWidth: railRowWidth, collapsed: collapsed)
                Color.clear.overlay(alignment: .leading) {
                    ShellGlyphView(glyph, filled: selected, size: Self.glyphSide)
                        .fixedSize()
                        .overlay(alignment: .topTrailing) {
                            if let warning {
                                mark(warning).offset(x: Self.dotSide / 2, y: -Self.dotSide / 2)
                                    .opacity(foldAmount)
                                    .accessibilityHidden(!collapsed)
                            }
                        }
                        .padding(.leading, inset)
                }
                .overlay(alignment: .leading) {
                    let start = inset + Self.glyphSide + HelmSpace.s4
                    HStack(spacing: HelmSpace.s3) {
                        Text(title).font(HelmText.rowTitle).lineLimit(1)
                        if let warning { mark(warning) }
                    }
                    .opacity(1 - foldAmount)
                    .allowsHitTesting(!collapsed && foldAmount == 0)
                    .accessibilityHidden(collapsed)
                    .frame(width: max(0, (titleWidth ?? geometry.size.width) - start - HelmSpace.s4), alignment: .leading)
                    .padding(.leading, start)
                }
            }
            .foregroundStyle(selected ? .primary : .secondary)
            .opacity(active ? 1 : HelmText.inactiveOpacity)
            .frame(height: Self.height)
            .clipped()
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(selected ? HelmSurface.rowSelection : (hover || shown == .hover) ? HelmSurface.rowHover : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(title)
        .accessibilityLabel(title)
        .accessibilityValue(spoken)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// The expanded inset is already within half a point of centre at the rail's width.
    /// Follow the actual width near that endpoint, not the instantaneous collapsed flag.
    static func glyphInset(width: CGFloat, railWidth: CGFloat?, collapsed: Bool) -> CGFloat {
        let centre = max(0, (width - glyphSide) / 2)
        guard let railWidth else { return collapsed ? centre : min(HelmSpace.s4, centre) }
        let correction = max(0, (railWidth - glyphSide) / 2 - HelmSpace.s4)
        return min(centre, HelmSpace.s4 + max(0, correction - abs(width - railWidth)))
    }

    /// The position and the note, or whichever of them the row has.
    private var spoken: String {
        switch (position, warning) {
        case let (position?, warning?): return HelmA11y.position(position.index, of: position.count, after: warning.spoken)
        case let (position?, nil): return HelmA11y.position(position.index, of: position.count)
        case let (nil, warning?): return warning.spoken
        case (nil, nil): return ""
        }
    }

    /// The row is on and cannot act. One fact, a small round mark; the pane the row leads to is where it
    /// is fixed.
    private func mark(_ warning: Warning) -> some View {
        Circle()
            .fill(HelmSignal.warning(increased: traits.increasedContrast))
            .frame(width: Self.dotSide, height: Self.dotSide)
            .help(warning.mark)
            .accessibilityLabel(warning.mark)
    }
}
