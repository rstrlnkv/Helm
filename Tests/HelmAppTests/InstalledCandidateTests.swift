import XCTest
import HelmTestSupport
@testable import HelmApp
@testable import HelmRuntime

@MainActor
final class InstalledCandidateTests: XCTestCase {
    func testCheckChangesOnlyTheBadgeAndRestoresOffline() async throws {
        let app = scratchDirectory("installed-rc").appendingPathComponent("Helm.app")
        let contents = app.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let plist = contents.appendingPathComponent("Info.plist")
        let fields = ["CFBundleIdentifier": "com.helm.app", "CFBundleShortVersionString": "0.12.0",
                      "CFBundleVersion": "2188", "HelmChannel": "RC"]
        try (fields as NSDictionary).write(to: plist)
        let helper = contents.appendingPathComponent("Helpers/Helm Launchpad.app/Contents/MacOS/Helm Launchpad")
        let binary = contents.appendingPathComponent("MacOS/Helm")
        for file in [helper, binary] {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(file.lastPathComponent.utf8).write(to: file)
        }
        let zip = app.deletingLastPathComponent().appendingPathComponent("Helm-0.12.0.zip")
        XCTAssertEqual(HelmProcess.run("/usr/bin/ditto", ["-c", "-k", "--keepParent", app.path, zip.path]).status, 0)
        let files = [zip, plist, binary, helper]
        let original = try files.map { try ReleaseDigest.sha256(ofFileAt: $0) }
        let local = UpdateService.Installed(version: "0.12.0", build: 2188, takesPublishedBuilds: true,
                                            location: app, candidate: true)
        let backing = InMemoryKeyValueStore()
        backing.set("beta", forKey: "updateChannel")
        let confirmed = Locked(false)
        let requests = LockedCount()
        let downloads = LockedCount()
        let stable = UpdateManifest(schema: 1, repository: "rstrlnkv/Helm",
            commit: String(repeating: "a", count: 40), tag: "v0.12.0", platform: "macOS",
            bundleID: "com.helm.app", helperID: "com.helm.app.launchpad", signatureKind: "adhoc",
            version: "0.12.0", phase: .stable, build: 2188, asset: "Helm-0.12.0.zip",
            sha256: original[0])
        XCTAssertTrue(stable.valid)
        func make() -> UpdateService {
            UpdateService(notices: FakeAutomationNotice(), store: AppSettings.store.over(InMemoryKeyValueStore()),
                          feed: { req in
                requests.bump()
                return (Data(), HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }, channelBacking: backing, installed: local, confirmStable: { confirmed.value },
                          download: { _ in downloads.bump(); throw URLError(.badURL) }, readPage: { _ in [stable] })
        }
        let service = make()
        XCTAssertEqual(service.installedBadge, "RC")
        service.checkNow()
        await waitUntil("unverified RC") { service.note == .upToDate }
        XCTAssertEqual(service.installedBadge, "RC")
        XCTAssertNil(service.available)
        confirmed.value = true
        service.checkNow()
        await waitUntil("confirmed status") { service.installedBadge == nil && !service.checking }
        XCTAssertEqual(service.installedPhase, .stable)
        XCTAssertEqual(service.channel, .beta)
        XCTAssertNil(service.available)
        XCTAssertTrue(local.matchesDisk())
        let restored = make()
        restored.setAutomaticChecks(false)
        restored.startChecking()
        defer { restored.stopChecking() }
        await waitUntil("offline confirmation") { restored.installedBadge == nil }
        XCTAssertEqual(requests.value, 2)
        XCTAssertEqual(restored.channel, .beta)
        confirmed.value = false
        restored.checkNow()
        await waitUntil("lost proof") { restored.note == .upToDate }
        XCTAssertEqual(restored.installedBadge, "RC")
        XCTAssertEqual(downloads.value, 0)
        XCTAssertEqual(try files.map { try ReleaseDigest.sha256(ofFileAt: $0) }, original)
    }
}

extension InstalledCandidateTests {
    func testOfflineFeedDoesNotOverruleLocalStatus() async {
        let service = UpdateService(notices: FakeAutomationNotice(), store: AppSettings.store.over(InMemoryKeyValueStore()),
                                    feed: { _ in throw URLError(.notConnectedToInternet) },
                                    channelBacking: InMemoryKeyValueStore(), installed: .init(candidate: true),
                                    confirmStable: { true })
        service.checkNow()
        await waitUntil("offline feed") { service.note == .checkFailed }
        XCTAssertNil(service.installedBadge)
        XCTAssertNil(service.available)
        XCTAssertEqual(service.installState, .idle)
    }

    func testOrdinaryBetaDoesNotConsultCandidateHistory() async {
        let calls = LockedCount()
        let service = UpdateService(notices: FakeAutomationNotice(), store: AppSettings.store.over(InMemoryKeyValueStore()),
                                    feed: { _ in throw URLError(.notConnectedToInternet) },
                                    channelBacking: InMemoryKeyValueStore(), installed: .init(phase: .beta),
                                    confirmStable: { calls.bump(); return true })
        service.checkNow()
        await waitUntil("ordinary check") { service.note == .checkFailed }
        XCTAssertEqual(calls.value, 0)
        XCTAssertEqual(service.installedPhase, .beta)
    }
}

extension InstalledCandidateTests {
    func testOverlappingChecksShareOneMeasurement() async {
        let calls = LockedCount()
        let gate = DispatchSemaphore(value: 0)
        let service = UpdateService(notices: FakeAutomationNotice(), store: AppSettings.store.over(InMemoryKeyValueStore()),
                                    feed: { _ in throw URLError(.notConnectedToInternet) },
                                    channelBacking: InMemoryKeyValueStore(), installed: .init(candidate: true),
                                    confirmStable: {
            calls.bump()
            return gate.wait(timeout: .now() + 5) == .success
        })
        service.setAutomaticChecks(false)
        service.startChecking()
        defer { service.stopChecking() }
        await waitUntil("measurement started") { calls.value == 1 }
        service.setChannel(.dev)
        await waitUntil("overlapping check") { service.checking }
        gate.signal()
        await waitUntil("newest check finished") { service.note == .checkFailed && !service.checking }
        XCTAssertEqual(calls.value, 1)
        XCTAssertEqual(service.channel, .dev)
        XCTAssertNil(service.installedBadge)
    }
}

extension InstalledCandidateTests {
    func testLocalHistoryRefreshIsIndependentOfTheStableFeedDeadline() async {
        let calls = LockedCount()
        let service = UpdateService(notices: FakeAutomationNotice(), store: AppSettings.store.over(InMemoryKeyValueStore()),
                                    feed: { _ in XCTFail("No network expected"); throw URLError(.badURL) },
                                    channelBacking: InMemoryKeyValueStore(), installed: .init(candidate: true),
                                    confirmStable: { calls.next() == 1 })
        service.setAutomaticChecks(false)
        service.checkOnLaunch()
        await waitUntil("initial confirmation") { service.installedPhase == .stable }
        service.checkOnLaunch(now: Date().addingTimeInterval(17990))
        await Task.yield()
        XCTAssertEqual(calls.value, 1)
        service.checkOnLaunch(now: Date().addingTimeInterval(18001))
        await waitUntil("updated local proof") { service.installedBadge == "RC" }
        XCTAssertEqual(calls.value, 2)
        XCTAssertEqual(service.channel, .stable)
    }
}
