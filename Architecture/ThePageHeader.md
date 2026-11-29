# The page header

In the settings window a page's header and its controls live in a row at the top of the card, drawn by `SettingsDetail` (`helmCardHeader`, `Sources/HelmUI/DesignSystem/HelmCardHeader.swift`): the name and status on the left, the page's tabs, actions and search beside it. Search starts as a magnifier by default. If the strip does not fit, a native menu shows every tab and marks the selection. Only the expanded Glass strip lives in `NSToolbar` (`SettingsToolbar`); Flat and the compact menu live in the card, and the toolbar remains installed without items.

## What a page declares

A page says what it wants — tabs, actions, search — through
`.helmHeaderContent(_:)`
(`Sources/HelmUI/DesignSystem/HelmHeaderContent.swift`), which publishes it as the preference `HelmHeaderContentKey`; the row reads it with `overlayPreferenceValue`, because the value carries closures cut from the page's state at its last body and a copy kept behind an `==` would hold the old ones. A module's UI target
never imports `HelmApp`. A page that never calls it shows the name and, for a status-bearing module, its status, and nothing else;
that is not an error state. `command grep -rln '\.helmHeaderContent(' Sources` lists the files that publish.

## The row's geometry

**The row uses the Figma UI Kit's `Toolbar` dimensions under both looks.** The row is 52 high: the controls are 36 high (`HelmHeaderActions.side`) with 8 above and below, and the row holds the 36 on a page that has no control (`HelmPageHeader`, `CardHeader.height`). The plate is 24 × 24, 14 pt from the card's left edge, and the name starts 12 pt after it (x = 50); the controls end 10 pt before the right edge (`CardHeader.leadingInset`, `trailingInset`, passed to `HelmPageHeader`; a header over a page on its own keeps 20 and 20, `HelmLayout.formInset`, and the content below the row still starts at 20).

`HeaderRowLayout` measures the name, the tab labels and the trailing runs (actions, then search). It keeps a gap after the name (`HeaderRowLayout.nameGap`, 36 pt) and before the nearest run (`HelmHeaderActions.gap`, 8 pt). In both looks the whole strip targets the detail card's midpoint, excluding the sidebar. The layout corrects for unequal row insets and tests both edges of the strip at that midpoint after budgeting search. Flat centres the painted capsule in the slot; Liquid Glass passes the same slot geometry to the native toolbar.

If the full strip cannot fit there, the row centres the native menu or shifts it just far enough to clear the other controls. Rows outside the Settings card environment can shift the full strip before using a menu. `HelmHeaderTabMenu` uses the same selection binding and lists the full labels. The closed menu budgets for the widest title, the native arrows and 9 pt of padding at each end. In a tighter row the native control fits inside that padding, so only its closed title can truncate. The window keeps its size across page changes.

## Flat tabs

`HelmHeaderTabs`: a 36 pt strip, 4 pt plate padding, a 28 pt pill (radius 14), 9 pt segment padding, 5 pt between segments, 13 pt Regular in every state. The pick slides to a pressed tab. Segment padding, the dot gaps, the type sizes, the icon width, the dot and the dimming are named once, `HelmTabNumbers` (`HelmHeaderTabs.swift`); the plate (4) and the gap between tabs (5) are named once as well, and the Glass strip's width is derived from them in `HelmTabsMetrics.total` (Flat lays its strip out itself); the pill is not named. The Glass strip's measure (`HelmTabsMetrics`) reads the named ones too and equals the Flat strip's width to within each word's rounding (under 1 pt per word: `word()` rounds up and the glyph's 16 is a constant), in every style, with and without dots.

SwiftUI snaps the expanded Flat strip's paint to backing pixels from the detail host's origin. `FlatTabPaintPhase` corrects that snap on the whole strip from the card-local slot centre and its actual drawn width. The layout and fit in points do not change; neither the compact menu nor a standalone strip uses the correction.

## Glass tabs

Under Glass an unbordered `NSToolbarItem` holds an `.extraLarge`, `.capsule` `NSSegmentedControl` inside a lifted `NSGlassEffectView` track. AppKit draws the lens at rest and under a held press. The reasons for the unbordered item, lift and item lifetime are in `Sources/HelmApp/SettingsToolbar.swift`.

`TabsStrip.makeControl` sets the native `.tabs` role on macOS 27 and later so AppKit can move the lens between icon segments. It leaves the default role on macOS 26. `TabsStrip.apply` requests `.medium` for each source symbol rather than inherit the extra-large control's scale. The point sizes and weight stay the same.

On macOS 27 and later, `TabsStrip.spacedSymbol` gives the icon-and-text image 4 pt of transparent space on the label side. It draws the configured 13 pt symbol at source size in a wider template and preserves the source height and baseline. The control still draws the full label and the lens. Neither the selection binding nor the segment geometry, dots, or accessibility overlay changes. Icon-only on both runtimes and icon-and-text on macOS 26 pass the native system symbol directly. Text-only takes no image. The mounted test checks the native role, direct symbol configuration, and mixed template metrics, not ink or motion. A macOS 27.3 lab matched the Flat ink gap and showed intermediate lens positions with in-process events. Matched captures and physical pointer checks of this candidate in signed Helm Dev are still pending.

AppKit can invoke the template drawing handler off the main thread. The handler captures only values and creates a fresh configured symbol on the drawing thread. `MixedTabDrawingTests` exercises the actual image representation on a background thread.

On macOS 27 and later the control receives `HelmTabsMetrics.tabWidths` directly. The mounted macOS 27.3 control fits with the 4 pt ends and 5 pt gaps that `HelmTabsMetrics.total` already budgets for the track and placeholder. The earlier calculation spread the gaps across the explicit widths and subtracted a 9 pt inset at each end, leaving the 27.3 fitting width of a two-tab control short of the track. macOS 26 keeps the earlier segment widths and insets. The fitting check does not measure rendered pixels or pointer motion.

`Sources/HelmApp/SettingsTabsStrip.swift` places each attention dot from the pill's center. On macOS 27 and later the accessibility frames cover the track's end padding and split interior gaps at their midpoints. The wider frames do not change dot placement or intercept presses; AppKit still handles pointer events.

A view with no sink, Launchpad's borderless panel (it cannot carry a toolbar) and the fixtures, gets `HelmHeaderTabs`' glass strip: one `GlassEffectContainer`, a glass capsule for the track and one for the pick.

## How the page reaches the toolbar

The Glass tab group mounts `HelmTabsRelay` (`Sources/HelmUI/DesignSystem/HelmTabsRelay.swift`) and declares through `HelmTabsSink` with an owner token. On resize it clears the declaration while compact without retiring the token the same group uses to restore its strip. A late word from an unmounted group cannot clear a new group. The expanded placeholder (`HelmTabsSlot`) reports where the strip fits. AppKit places the toolbar items on whole-point boundaries on macOS 27.3. `SettingsToolbar` reserves only the whole-point span that encloses the capsule, then positions the capsule, dots and accessibility frames together inside the item at the card midpoint. That span can include a fractional gutter in the row's existing clearance; the viewer can receive input there, but the gutter is not a tab.

The toolbar remembers the offset from the window's leading edge once AppKit has placed both items. On return from Flat it uses that measurement to set the spacer, enclosing span and capsule inset before inserting the items. The first allocation need not use the previous strip's spacer. Before the toolbar has a measurement, it starts with the small spacer and measures the mounted items. Attachment schedules the same deferred solve as spacer reinsertion. That solve checks the current slot and mounted viewers; it does not replace the tab control or change its selection.

To read the coordinates on local Helm Dev, quit only Helm Dev, start `log stream --level debug --predicate 'subsystem == "com.helm.app.dev" AND category == "TabsGeometry"'`, then launch `open -a '/Applications/Helm Dev.app' --args -HelmTraceTabs` from a second terminal. The trace reports the card header, the Flat strip or compact menu, and the Glass slot and native capsule. Rectangles are `x,y,width,height` in window content points from the upper left. `deltaX` subtracts the slot midpoint from the native capsule midpoint. `cardX` names the card axis, and `cardDeltaX` subtracts it from the native capsule midpoint. Both deltas read the capsule midpoint as a point; AppKit may round a rectangle's edges separately. The trace does not round to a fixed number of decimals; `-` means unavailable. These are layout readings, not rendered animation frames. Quit and reopen normally to stop tracing. The published app, even on the dev channel, does not enable it. The trace reads no titles, selection or search text.

The toolbar is 52 pt tall and centres its items at y 26 while the row centres at y 34. The tabs' item adds twice the card inset above the control (`TabsStrip.lift`) to align the control with the row. The toolbar holds only the spacer and the expanded Glass strip, and is empty under Flat, on a page without tabs, or when the tabs are a menu. The sidebar holds the title bar's Flat band (`ShellGeometry.titleBand`) because the toolbar grows its safe area, and with the toolbar the window's three buttons stand lower and further right (`ShellGeometry.toolbarShift`; `ShellWindowButtons.placed` holds them at one place under both looks, reading the window's own state: `window.toolbar?.isVisible`).

## Actions

`HelmHeaderActions`: **the row holds the room of every declared action, visible or not**, so the actions that stay do not slide when another comes or goes. Under Flat one capsule of `HelmSurface.barPlate` stands behind the visible actions only, 36 high; under Glass the buttons are joined glass buttons.

Header menus use native checkmarked choices and plain commands. Their controls do not inherit the page's custom toggle style, which cannot supply a native menu row.

## Search

`HelmHeaderSearch` starts as a 36 pt magnifier by default. Activation replaces it in the same row with a focused `NSSearchField`, up to 283 pt wide. Focusing a field that is already visible also enters editing mode. `HeaderRowLayout` makes room by folding the tab strip into a menu and, if needed, giving the editor less than its ideal width. The right edge stays put. Changing the toolbar style changes the capsule surface without remounting the editor. The field uses the page's binding and does not save recents.

## The header band's material

Where `HelmBandChoice` lets Helm draw its own band, Flat and Glass use the same `.bar` material over scrollable content. The fill and bottom rule follow the current theme and scroll or hover state, not the toolbar style. There is no separate dark shade under the Glass controls.

`HeaderEdgeLight` animates only the fill and bottom rule. The header contents do not inherit that animation when tab labels change in the same update. The native Glass selection lens is still owned by AppKit.

## Where the row is drawn, and where it is not

The window sets the environment value `helmHeaderInCard` (`SettingsWindow`); where it is true, `helmPageHeader` draws no row in the page and `helmPageBar(title:)` reports the page's name (`HelmPageTitleKey`) and whether its scroll view has moved under the row (`HelmPageScrolledKey`) up to the card. Where it is false — a sheet, a page mounted on its own, a test — `helmPageHeader` draws the header in the page (`HelmPageHeader`) rather than in a card that does not exist for it (§ The header strip, below), and `helmPageBar` does nothing: a page that uses only it, like About, has no header outside the card, and `LogView` draws its own row by its own `inCard` check.

The look of the tabs and the actions, Flat or Liquid Glass, is `\.helmBarAppearance`, set from the stored choice (`HelmBarAppearance`; General's row "Toolbar style").

## The header strip

The header strip is the system's 52 pt and lies over the page rather than above it:
`helmPageHeader` (`Sources/HelmUI/DesignSystem/HelmPageHeader.swift`) applies it as
a modifier, so content scrolls behind its material. A page whose top band stays put
draws `HelmPageHeader` as an ordinary view and gets no scroll-edge material.

Over a scroll view there is no rule at rest; the whole strip lights for three
reasons — the pointer on it while the window is key, the page scrolled underneath,
the page declaring that what sits under the band is not a scroll view — from one
answer, `HelmPageHeader.isLit`, which feeds both the fill and the rule.

In the settings window the row is that header (`helmCardHeader`, `overContent: true`) with the page's scroll report (`HelmPageScrolledKey`) read at the pane's root, so the light is the header's own, and
whether the band is drawn at all depends on the system: `HelmBandChoice`
(`Sources/HelmUI/DesignSystem/HelmBandChoice.swift`) is read once from the running
macOS and handed down as one value, and its header holds the 26-versus-27 reasoning.

## The row's choices and its menu

Three stored choices change what the row draws, read from the environment value `helmHeaderChoices` (`Sources/HelmUI/DesignSystem/HelmHeaderChoices.swift`), which the window sets at the pane's root from `AppSettings.headerChoices` and updates on `.helmHeaderChoicesChanged`. Never an `.id`: the page below is not rebuilt for a choice it does not draw, and under Flat (and on Launchpad) `HelmHeaderTabs` keeps its pick and its namespace across a change, so the pick keeps sliding.

- `PageBarStyle` (`pageBarStyle`): `moduleName`, "With Icon", is the plate before the name; `windowTitle`, "Without Icon", is the name alone. The status stays under both.
- `HeaderTabLabels` (`tabLabels`): `text`, `icons` (SF Symbol, Regular 15, the word as tooltip and accessibility label, the attention dot on the glyph) or `iconsAndText` (glyph, 6 pt, word). Every `HelmHeaderTab` carries its `symbol`. Geometry is the Kit's in all three.
- `collapseSearch` (`AppSettings.alwaysCollapseSearch`, key `alwaysCollapseSearch`), "Always Collapse Search": on when the key is absent. A stored off preference starts with an inline field where its full width fits. A click or ⌘F expands and focuses the compact search in the toolbar. Escape clears a non-empty field first and ends editing in an empty one. A click outside the editor but inside its window ends editing after reaching its target. A drag, an unmatched mouse-up, or a press outside the window frame does not. Once editing ends, the resting layout follows the preference and available width. The button indicates an active query; collapsing it does not clear the query. The shortcut runs in the owning key window (`HelmHeaderSearchAnchor.Monitor`), and the expansion state is keyed by the page.

None is sealed: nothing unattended reads them. The row has a right-click menu (`HeaderBarMenu`, whose doc comment lists its parts): Tab labels only where the page on screen declared tabs in its row, which the window reads from the declaration the row draws (`HelmPageHeaderFactsKey`, mirrored into `SettingsModel.pageHasTabs`), so the menu and the row cannot disagree, and Always Collapse Search only where the page declared a search (the same key, mirrored into `SettingsModel.pageHasSearch`), absent rather than dimmed elsewhere. The row does not draw it: `SettingsWindow` pops an `NSMenu` up, built each time from the store, and its writes go through `AppSettings`. A SwiftUI `.contextMenu` on the row never opens for a person, since the title bar view takes the press first.
