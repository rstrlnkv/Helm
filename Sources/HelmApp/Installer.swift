import AppKit
import Foundation
import HelmRuntime

/// Silent in-app installer for ad-hoc builds. Unzips a self-downloaded app bundle
/// (no quarantine, so no Gatekeeper prompt), then hands off to a small detached
/// script that waits for this process to quit, swaps the bundle in place, and
/// relaunches. The running app cannot overwrite its own bundle, hence the script.
enum Installer {
    enum InstallError: Error { case unzipFailed, appNotFound, versionMismatch(String), notReplaceable, identityMismatch }

    /// Unzips `zipURL`, validates the bundle, then swaps + relaunches (terminates the app).
    /// Runs on the main actor; the work is quick for a ~2 MB archive.
    @MainActor
    static func installZip(at zipURL: URL, expectedVersion: String) throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory
            .appendingPathComponent("HelmUpdate-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)

        // Unzip with ditto (handles the ditto-produced archive + preserves the signature).
        guard HelmProcess.run("/usr/bin/ditto", ["-x", "-k", zipURL.path, work.path]).status == 0
        else { throw InstallError.unzipFailed }

        // The downloaded archive is consumed — drop it now so it never lingers.
        try? fm.removeItem(at: zipURL)

        guard let newApp = firstAppBundle(in: work, fm: fm) else { throw InstallError.appNotFound }

        try validatePayload(newApp, expectedVersion: expectedVersion,
                            installedID: Bundle.main.bundleIdentifier)

        let installPath = Bundle.main.bundlePath
        guard fm.isWritableFile(atPath: (installPath as NSString).deletingLastPathComponent)
                || fm.isWritableFile(atPath: installPath) else {
            throw InstallError.notReplaceable
        }

        try launchSwapScript(newApp: newApp.path, installPath: installPath, workDir: work.path)
        NSApp.terminate(nil)
    }

    // MARK: - Helpers

    private static func firstAppBundle(in dir: URL, fm: FileManager) -> URL? {
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return nil }
        return items.first { $0.pathExtension == "app" }
    }

    private static func info(ofBundleAt app: URL) -> [String: Any]? {
        let plist = app.appendingPathComponent("Contents/Info.plist")
        return NSDictionary(contentsOf: plist) as? [String: Any]
    }

    /// Check the unpacked manifest before handing anything to the swap script.
    static func validatePayload(_ app: URL, expectedVersion: String, installedID: String?) throws {
        let plist = info(ofBundleAt: app)
        let version = plist?["CFBundleShortVersionString"] as? String ?? ""
        guard accepts(version: version, build: plist?["CFBundleVersion"] as? String,
                      channel: plist?["HelmChannel"] as? String, expected: expectedVersion)
        else { throw InstallError.versionMismatch(version) }
        guard let installedID, let payloadID = plist?["CFBundleIdentifier"] as? String,
              installedID == payloadID else { throw InstallError.identityMismatch }
    }

    /// Whether a downloaded bundle (its CFBundleShortVersionString and
    /// CFBundleVersion) is the release `expected` names. A build tag
    /// (`v0.11.1.BETA.1620`) names a version and a build, and a bundle carries
    /// the two apart, so both must match. Canonical prereleases also name the
    /// channel and require the exact bare bundle version. Other legacy tags
    /// are compared with the short version alone.
    static func accepts(version: String, build: String?, channel: String? = nil, expected: String) -> Bool {
        if UpdateVersion.isCanonicalPrereleaseFamily(expected) {
            guard let tag = UpdateVersion.canonicalPrerelease(expected) else { return false }
            return version == tag.version && build == String(tag.build) && channel == tag.channel.rawValue
        }
        guard let tag = UpdateVersion.buildTag(expected) else {
            return sameVersion(version, expected)
        }
        return sameVersion(version, tag.core.map(String.init).joined(separator: "."))
            && build == String(tag.build)
    }

    /// Compares versions ignoring a leading "v" (tag "v0.4.0" vs bundle "0.4.0").
    private static func sameVersion(_ a: String, _ b: String) -> Bool {
        func norm(_ s: String) -> String {
            (s.hasPrefix("v") || s.hasPrefix("V")) ? String(s.dropFirst()) : s
        }
        return norm(a) == norm(b)
    }

    private static func launchSwapScript(newApp: String, installPath: String, workDir: String) throws {
        // Keep the script OUTSIDE workDir so it can delete workDir (which holds the
        // unzipped bundle) as its final act without unlinking itself mid-run.
        let scriptURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("HelmSwap-\(UUID().uuidString).sh")
        let pid = ProcessInfo.processInfo.processIdentifier
        // Quote-safe: paths are passed as positional args, not interpolated into commands.
        let script = """
        #!/bin/bash
        NEW="$1"; INSTALL="$2"; PID="$3"; WORK="$4"; SELF="$5"
        # Wait for the running Helm to exit before touching its bundle.
        while /bin/kill -0 "$PID" 2>/dev/null; do /bin/sleep 0.2; done
        /bin/sleep 0.3
        /bin/rm -rf "$INSTALL"
        /usr/bin/ditto "$NEW" "$INSTALL"
        /usr/bin/xattr -cr "$INSTALL" 2>/dev/null || true
        /usr/bin/open "$INSTALL"
        # Clean up every temp artifact: unzipped bundle dir, then this script.
        /bin/rm -rf "$WORK"
        /bin/rm -f "$SELF"
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)

        // The one spawn here that is not `HelmProcess`: that runner reads the
        // child to EOF and waits for its status, and this child is waiting for
        // *this* process to exit before it does any work.
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/bash")
        proc.arguments = [scriptURL.path, newApp, installPath, String(pid), workDir, scriptURL.path]
        // Detach: the script must outlive this process (it swaps + relaunches us).
        proc.standardOutput = nil
        proc.standardError = nil
        try proc.run()
    }
}
