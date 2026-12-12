import SwiftUI

/// The magnifier becomes an editor in the same toolbar row. The layout can fold the tabs and give the field
/// less than its ideal width without losing the query or taking focus away.
struct HelmHeaderSearch: View {
    /// The Kit's Search Field (Figma 8:102), the owner's size. The Log page's French prompt reads uncut in it; no other prompt was measured.
    nonisolated static let width: CGFloat = 283
    nonisolated static let minimumEditorWidth: CGFloat = 120

    let search: HelmHeaderQuery
    @Environment(\.helmBarAppearance) private var appearance
    @Environment(\.helmHeaderChoices) private var choices
    @State private var showsEditor = false
    @State private var focusRequest: UUID?

    init(search: HelmHeaderQuery) { self.search = search }

    private var mode: HeaderSearchMode {
        if showsEditor { return .editing }
        return choices.collapseSearch ? .button : .automatic
    }

    var body: some View {
        GeometryReader { proxy in
            GlassEffectContainer {
                Group {
                    if proxy.size.width <= HelmHeaderActions.side {
                        magnifier
                    } else {
                        editor.frame(width: proxy.size.width, height: HelmHeaderActions.side)
                    }
                }
                // Change the surface, not the identity of the AppKit editor it carries.
                .background(appearance == .flat ? HelmSurface.barPlate : .clear, in: Capsule())
                .glassEffect(appearance == .liquidGlass ? .regular.interactive() : .identity, in: Capsule())
            }
        }
        .layoutValue(key: HeaderRoleKey.self, value: .search)
        .layoutValue(key: HeaderSearchModeKey.self, value: mode)
    }

    private var magnifier: some View {
        let query = search.text.wrappedValue
        return Button(action: openEditor) {
            Image(systemName: query.isEmpty ? "magnifyingglass" : "magnifyingglass.circle.fill")
                .font(.system(size: 13, weight: .medium))
                .imageScale(.large)
                .frame(width: HelmHeaderActions.side, height: HelmHeaderActions.side)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(HelmA11y.searchField)
        .accessibilityValue(Text(verbatim: query), isEnabled: !query.isEmpty)
        .help(HelmA11y.searchField)
        .background { HelmHeaderSearchAnchor(find: openEditor).accessibilityHidden(true) }
    }

    private var editor: HelmHeaderSearchField {
        let dismiss: (() -> Void)? = showsEditor ? { dismissEditor() } : nil
        return HelmHeaderSearchField(search: search, focusRequest: focusRequest,
                                     find: openEditor, beginEditing: { showsEditor = true }, dismiss: dismiss)
    }

    private func openEditor() {
        showsEditor = true
        focusRequest = UUID()
    }

    private func dismissEditor() {
        showsEditor = false
        focusRequest = nil
    }
}
