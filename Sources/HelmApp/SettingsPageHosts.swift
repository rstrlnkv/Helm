import AppKit
import HelmUI
import SwiftUI

/// About is prelaid out with General. General mounts only on first selection; both stay mounted afterward.
struct SettingsPageHosts: View {
    let showGeneral: Bool?
    let devGeometry: DevWindowGeometry
    @State private var prepared = false
    @State private var generalScrolled = false
    @State private var aboutScrolled = false

    var body: some View {
        if showGeneral != nil || prepared {
            Pages(showGeneral: showGeneral, geometry: devGeometry, generalScrolled: $generalScrolled, aboutScrolled: $aboutScrolled)
                .onAppear { prepared = true }
                .ignoresSafeArea(.container, edges: .top)
                // Only the visible page owns the header's edge. Neither page owns Journal's.
                .transformPreference(HelmPageScrolledKey.self) { scrolled in
                    scrolled = showGeneral.map { $0 ? generalScrolled : aboutScrolled } ?? false
                }
        }
    }

    private struct Pages: NSViewRepresentable {
        let showGeneral: Bool?
        let geometry: DevWindowGeometry
        @Binding var generalScrolled: Bool
        @Binding var aboutScrolled: Bool
        @Environment(\.helmFullDiskAccessProbe) private var probe

        func makeNSView(context: Context) -> Pair {
            Pair(about: host(AboutHelmView(devGeometry: geometry), scrolled: $aboutScrolled))
        }

        func updateNSView(_ pair: Pair, context: Context) {
            pair.isHidden = showGeneral == nil
            pair.setAccessibilityHidden(showGeneral == nil)
            if let showGeneral {
                pair.show(general: showGeneral) { host(MenuBarSettingsView(), scrolled: $generalScrolled) }
            }
        }

        private func host<V: View>(_ page: V, scrolled: Binding<Bool>) -> NSView {
            let root = page.scrollContentBackground(.hidden)
                .environment(\.helmHeaderInCard, true)
                .environment(\.helmFullDiskAccessProbe, probe)
                .onPreferenceChange(HelmPageScrolledKey.self) { scrolled.wrappedValue = $0 }
                .helmRoot()
                // The outer inset can't reach the scroll view in a separate hosting root.
                .safeAreaInset(edge: .top, spacing: 0) { Color.clear.frame(height: HelmCardHeaderBand.height) }
            let host = NSHostingView(rootView: root)
            host.sizingOptions = []
            host.safeAreaRegions = []
            return host
        }
    }

    private final class Pair: NSView {
        private var general: NSView?
        let about: NSView
        private var prepared = false

        init(about: NSView) {
            self.about = about
            super.init(frame: .zero)
            addSubview(about)
        }

        required init?(coder: NSCoder) { fatalError("not supported") }

        override func layout() {
            super.layout()
            general?.frame = bounds
            about.frame = bounds
            guard !prepared, window != nil, !bounds.isEmpty else { return }
            prepared = true
            general?.layoutSubtreeIfNeeded()
            about.layoutSubtreeIfNeeded()
        }

        func show(general selected: Bool, makeGeneral: () -> NSView) {
            if selected, general == nil {
                let page = makeGeneral()
                general = page
                page.frame = bounds
                addSubview(page)
            }
            guard about.isHidden != selected else { return }
            general?.isHidden = !selected
            about.isHidden = selected
            general?.setAccessibilityHidden(!selected)
            about.setAccessibilityHidden(selected)
        }
    }
}
