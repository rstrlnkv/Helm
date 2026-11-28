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
    @State private var focusRequest = 0

    init(search: HelmHeaderQuery) { self.search = search }

    private var mode: HeaderSearchMode {
        if showsEditor { return .editing }
        return choices.collapseSearch ? .button : .automatic
    }

    var body: some View {
        GeometryReader { proxy in
            if proxy.size.width <= HelmHeaderActions.side {
                let query = search.text.wrappedValue
                Button(action: openEditor) {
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
                .helmBarCapsule(appearance, glass: .regular.interactive())
                .background {
                    HelmHeaderSearchAnchor(find: openEditor).accessibilityHidden(true)
                }
            } else {
                editor
                    .frame(width: proxy.size.width, height: HelmHeaderActions.side)
                    .helmBarCapsule(appearance, glass: .regular.interactive())
            }
        }
        .layoutValue(key: HeaderRoleKey.self, value: .search)
        .layoutValue(key: HeaderSearchModeKey.self, value: mode)
    }

    private var editor: HelmHeaderSearchField {
        let dismiss: (() -> Void)? = showsEditor ? { dismissEditor() } : nil
        return HelmHeaderSearchField(search: search, focusRequest: showsEditor ? focusRequest : 0, dismiss: dismiss)
    }

    private func openEditor() {
        showsEditor = true
        focusRequest += 1
    }

    private func dismissEditor() {
        if showsEditor { showsEditor = false }
    }
}
