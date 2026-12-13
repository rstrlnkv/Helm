// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Helm

import AppKit
import HelmRuntime

/// Returns Helm to the state it is in just after installation.
///
/// The steps and their order are `ResetPlan.order`, and the first of them is not
/// a deletion: Helm can change things outside its own two folders (the list is in
/// Architecture/GivingEverythingBack.md), and some of them only the module that
/// put them there can take back. So the engines are asked first, while their
/// settings still exist and while there is somebody at the screen to answer
/// what the asking can raise. Then the saved state on disk and the diagnostics
/// log go to the Trash in one call, then every preference. The log does not
/// outlast the state: `HelmTrash.remove` takes the shortest path first, the log
/// folder before Application Support, so a failed trash leaves its reason only
/// in the log folder the logger makes again while logging is on. That log
/// survives the next launch: the purge latch inside the trashed folder is
/// written again (`.relatchTheLogPurge`) before the relaunch.
///
/// **To the Trash, not to `unlink`.** Everywhere else in Helm removal is
/// recoverable, and somebody who presses this by accident must be able to get
/// their Autopilot rules back. The one exception is preferences, which live in
/// `UserDefaults` and cannot be trashed — they are simply forgotten.
///
/// Helm does not and cannot revoke its own TCC grants; Full Disk Access and
/// Accessibility are macOS's to give and the person's to take back in System
/// Settings. Nothing here pretends otherwise.
@MainActor enum ResetEverything {

    static func run() {
        run(standInIsLive: ModuleHost.shared.anyStandsIn, perform: carryOut)
    }

    /// The steps are `ResetPlan.order`; `perform` is the seam a test drives it through.
    static func run(standInIsLive: Bool, perform: (ResetPlan.Step) -> Void) {
        // A stand-in engine would not give back what the real one holds, and the
        // reset would forget the real settings that say the module ran.
        guard !standInIsLive else {
            HelmLog.shared.warn("host", "refused: a stand-in engine is live, reset everything not run")
            return
        }
        for step in ResetPlan.order { perform(step) }
    }

    /// The switch is exhaustive: a step added to the plan and not carried out
    /// here is a build error rather than a promise nothing keeps.
    private static func carryOut(_ step: ResetPlan.Step) {
        switch step {
        case .handBackWhatIsOutsideHelm: ModuleHost.shared.handBackSystemState()
        case .giveBackTheLoginItem: LoginItem.setEnabled(false)
        case .stopEveryModule: ModuleHost.shared.shutdown()
        case .trashHelmsOwnFolders: trashHelmsOwnFolders()
        case .relatchTheLogPurge: HelmLog.shared.rewritePurgeLatch()
        case .forgetPreferences: forgetPreferences()
        case .relaunch: relaunch()
        }
    }

    private static func trashHelmsOwnFolders() {
        let home = NSHomeDirectory()
        let paths = ResetPlan.trashPaths(home: home, identifier: Bundle.main.bundleIdentifier)
            .filter { FileManager.default.fileExists(atPath: $0) }

        let approved = UserFileScope.approve(paths)
        let result = HelmTrash.remove(approved: approved.allowed, outOfScope: approved.refused, module: "reset")
        HelmLog.shared.info("reset",
                            "removed \(result.removed.count), refused \(result.refused.count)")
    }

    /// Last of the removals, after both folders have gone to the Trash.
    private static func forgetPreferences() {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        UserDefaults.standard.removePersistentDomain(forName: bundleID)
        UserDefaults.standard.synchronize()
    }

    /// A fresh process, because half of what was just forgotten is held in
    /// memory by objects that read it once at launch — the module host, the
    /// status item, every view model. Reading them back would show the old
    /// state over the new nothing.
    private static func relaunch() {
        let url = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }
}
