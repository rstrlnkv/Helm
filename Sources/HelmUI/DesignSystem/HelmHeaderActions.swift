import SwiftUI

/// **The page's actions in the header row: one run of glyph buttons, every declared one's width held.**
///
/// A page shows some of its actions on some of its tabs only (`HelmHeaderAction.isVisible`); the room of
/// every declared one is kept, so the ones that stay do not slide when another comes or goes. Under
/// `.liquidGlass` each button wears the system's glass, joined into one group; under `.flat` one capsule of
/// `HelmSurface.barPlate`, 36 high, stands behind the visible glyphs only. Pressing runs the action's own closure — there is no model between.
struct HelmHeaderActions: View {
    let actions: [HelmHeaderAction]

    @Namespace private var glassSpace
    @Environment(\.helmBarAppearance) private var appearance
    @Environment(\.helmTraits) private var traits

    /// **The one gap of the header row**: tabs to actions, actions to search, tabs to search. The Kit's 8.
    nonisolated static let gap = HelmSpace.s4
    /// 36 pt — the Kit's control height (the row is this with 8 above and below, `CardHeader.height`), the tab strip's and the search's too.
    nonisolated static let side = CGFloat(36)
    /// A disabled glyph's dimming, fit to what AppKit's own disabled toolbar glyph reads back on screen, per
    /// appearance.
    private static let disabledGlyphOpacityDark = 0.49
    private static let disabledGlyphOpacityLight = 0.60

    var body: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 0) {
                ForEach(actions, id: \.id) { _ in Color.clear.frame(width: Self.side, height: Self.side) }
            }
            .hidden()
            .accessibilityHidden(true)

            GlassEffectContainer(spacing: HelmSpace.s4) {
                HStack(spacing: 0) {
                    ForEach(actions.filter(\.isVisible), id: \.id) { action in
                        backing(control(action).help(action.title).disabled(!action.isEnabled), for: action)
                    }
                }
                .background {
                    if appearance == .flat, actions.contains(where: \.isVisible) {
                        Capsule(style: .continuous).fill(HelmSurface.barPlate)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func backing(_ content: some View, for action: HelmHeaderAction) -> some View {
        switch appearance {
        case .liquidGlass:
            content
                .glassEffect(.regular.interactive())
                .glassEffectID(action.id, in: glassSpace)
                .glassEffectUnion(id: "actions", namespace: glassSpace)
        case .flat:
            content
        }
    }

    /// A disabled glyph's own dimming. An inactive window dims the whole row at once (`CardHeader`), so
    /// nothing here answers to it.
    private func opacity(disabled: Bool) -> Double {
        guard disabled else { return 1 }
        return traits.scheme == .dark ? Self.disabledGlyphOpacityDark : Self.disabledGlyphOpacityLight
    }

    private func glyph(_ action: HelmHeaderAction, symbol: String? = nil) -> some View {
        Label(action.title, systemImage: symbol ?? action.symbol)
            .font(.system(size: 13, weight: .medium))
            .imageScale(.large)
            .labelStyle(.iconOnly)
            .helmSteadySpin(action.isBusy)
            .frame(width: Self.side, height: Self.side)
            .contentShape(Rectangle())
            .opacity(opacity(disabled: !action.isEnabled))
    }

    @ViewBuilder
    private func control(_ action: HelmHeaderAction) -> some View {
        switch action.kind {
        case .button(let perform):
            Button(action: perform) { glyph(action) }.buttonStyle(.plain)
        case .toggle(let isOn, let perform):
            if let face = action.toggleFace {
                Button(action: perform) { glyph(action, symbol: face.symbol(isOn: isOn, on: action.symbol)) }
                    .buttonStyle(.plain)
                    .accessibilityValue(face.value(isOn: isOn))
            } else {
                Button(action: perform) {
                    if isOn { glyph(action).foregroundStyle(Color.accentColor) } else { glyph(action) }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        case .menu(let items):
            Menu {
                ForEach(items, id: \.id) { item in
                    // The hosting root styles controls as page rows; a menu needs native items instead.
                    if let isOn = item.isOn {
                        Toggle(item.title, isOn: Binding(get: { isOn }, set: { _ in item.perform() }))
                            .toggleStyle(.automatic)
                            .disabled(!item.isEnabled)
                    } else {
                        Button(item.title, action: item.perform)
                            .buttonStyle(.automatic)
                            .disabled(!item.isEnabled)
                    }
                }
            } label: {
                glyph(action)
            }
            .menuIndicator(.hidden)
            // `.menuStyle(.button)` drops the pull-down bezel, which would make a menu wider than the 36 pt
            // every other action takes and so than the room held for it.
            .menuStyle(.button)
            .buttonStyle(.plain)
        }
    }
}
