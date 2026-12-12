import AppKit
import SwiftUI
import HelmTestSupport
import HelmUI
@testable import HelmApp

/// **A page mounted under the header row of the card** — the fixture that types into the inline search field.
/// It opts out of the collapsed default so tests that send text directly start with a mounted editor.
///
/// The row is the one the settings window draws (`helmCardHeader`, `HelmCardHeader.swift`), with
/// `helmHeaderInCard` set the way `makeShell` sets it, so a page declares into the preference the row reads
/// (`helmHeaderContent`) and the row draws what it declared, in the mount's own hosting view. The families that use it
/// live in `HelmAppTests` because the fixture needs the host's own types (`ShellPageIdentity`;
/// Architecture/Targets.md § Targets).
///
/// `selection` is what the row's name and status are read from (`ShellPageIdentity`); the declaration reaches the
/// row a turn after the page mounts, so a caller waits for what it reads (`waitUntil`) before it reads it.
@MainActor
struct LivePageUnderTheHeaderFixture {
    let mount: MountedRender

    init<V: View>(_ view: V, selection: SettingsSelection, width: CGFloat, height: CGFloat,
                  appearance: NSAppearance.Name = .aqua) {
        let identity = ShellPageIdentity.of(selection, host: ModuleHost.shared)
        mount = MountedRender(view.frame(maxWidth: .infinity, maxHeight: .infinity)
                                  .environment(\.helmHeaderInCard, true)
                                  .helmCardHeader(symbol: identity.symbol, tint: identity.tint,
                                                  title: identity.title, status: identity.status)
                                  .environment(\.helmHeaderChoices, HelmHeaderChoices(
                                      pageBar: .moduleName, tabLabels: .text, collapseSearch: false)),
                              width: width, height: height, appearance: appearance)
    }

    func drop() {
        mount.drop()
    }

    /// The field of the header row's search (`MountedRender.searchField`); nil where the page declared none.
    var searchField: NSSearchField? {
        mount.searchField
    }
}
