import HelmRuntime
import HelmUI
import HelmTestSupport
import XCTest
@testable import HelmApp

/// **The page header's three choices are settings, and the launch purge does not delete them.**
///
/// `module.app.pageBarStyle`, `module.app.toolbarSwitcherStyle` and `module.app.alwaysCollapseSearch` stay out of
/// `ObsoleteDefaults.retired`: a key listed there is purged at the next launch. `ObsoleteDefaultsTests` scans only
/// `Sources/HelmApp` for the literal, so this is where the spellings are put side by side.
@MainActor
final class TheHeaderChoicesAreSettingsAgainTests: XCTestCase {

    func testTheRestoredHeaderKeysAreNoLongerRetired() {
        for key in ["module.app." + PageBarStyle.storageKey, "module.app." + HeaderTabLabels.storageKey,
                    "module.app.alwaysCollapseSearch"] {
            XCTAssertFalse(ObsoleteDefaults.retired.contains(key), """
                \(key) is a setting again and is still on the purge list, so the launch \
                after the one that saves it deletes it.
                """)
        }
    }

    func testAChoiceSurvivesTheLaunchPurge() {
        let store = InMemoryKeyValueStore()
        store.raw = ["module.app.pageBarStyle": "windowTitle", "module.app.toolbarSwitcherStyle": "icons",
                     "module.app.alwaysCollapseSearch": true]
        ObsoleteDefaults.purge(from: store)
        let app = AppSettings.store.over(store)
        XCTAssertEqual(AppSettings.pageBarStyle(in: app), .windowTitle)
        XCTAssertEqual(AppSettings.tabLabels(in: app), .icons)
        XCTAssertTrue(AppSettings.alwaysCollapseSearch(in: app))
    }

    func testSearchDefaultsToCompactWithoutWritingAChoice() {
        let store = InMemoryKeyValueStore()
        let app = AppSettings.store.over(store)
        XCTAssertTrue(AppSettings.alwaysCollapseSearch(in: app), "an absent setting must read as compact")
        XCTAssertTrue(HelmHeaderChoices.standard.collapseSearch, "the unconfigured header must also be compact")
        XCTAssertTrue(HelmHeaderChoices(pageBar: .moduleName, tabLabels: .text).collapseSearch)
        XCTAssertNil(store.raw["module.app.alwaysCollapseSearch"], "reading the default must not record a choice")
    }

    func testAStoredWideSearchOptOutIsNotOverwrittenByTheDefault() {
        let store = InMemoryKeyValueStore()
        let app = AppSettings.store.over(store)
        store.raw["module.app.alwaysCollapseSearch"] = false
        ObsoleteDefaults.purge(from: store)
        XCTAssertFalse(AppSettings.alwaysCollapseSearch(in: app), "an explicit false is not an absent choice")
        XCTAssertEqual(store.raw["module.app.alwaysCollapseSearch"] as? Bool, false)
    }

    func testTheLongGoneFourthSpellingReadsAsText() {
        XCTAssertEqual(HeaderTabLabels(stored: "iconsNamingSelected"), .text)
        XCTAssertEqual(PageBarStyle(stored: "nonsense"), .moduleName)
    }

    func testAWriteEqualToTheStoredValueIsRefused() {
        let store = InMemoryKeyValueStore()
        let app = AppSettings.store.over(store)
        let posted = LockedCount()
        let token = NotificationCenter.default.addObserver(forName: .helmHeaderChoicesChanged, object: nil,
                                                           queue: nil) { _ in posted.bump() }
        defer { NotificationCenter.default.removeObserver(token) }
        AppSettings.setPageBarStyle(.moduleName, in: app)
        AppSettings.setTabLabels(.text, in: app)
        AppSettings.setAlwaysCollapseSearch(true, in: app)
        XCTAssertEqual(posted.value, 0, "writing the value already read posted a change")
        AppSettings.setPageBarStyle(.windowTitle, in: app)
        AppSettings.setTabLabels(.iconsAndText, in: app)
        AppSettings.setAlwaysCollapseSearch(false, in: app)
        XCTAssertEqual(posted.value, 3)
        XCTAssertEqual(store.raw["module.app.alwaysCollapseSearch"] as? Bool, false)
        XCTAssertTrue(AppSettings.headerChoices.collapseSearch == AppSettings.alwaysCollapseSearch)
        XCTAssertEqual(AppSettings.pageBarStyle(in: app), .windowTitle)
    }
}
