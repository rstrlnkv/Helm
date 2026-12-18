import CryptoKit
import HelmAppStrings
import HelmUI
import HelmTestSupport
import XCTest
@testable import HelmApp
@testable import HelmRuntime

@MainActor
final class UpdateDownloadTests: XCTestCase {
    func testCurrentSecondIsAlreadyACompletedCheck() {
        let stamp = 1_800_000_000
        let now = Date(timeIntervalSince1970: Double(stamp))
        XCTAssertEqual(AboutUpdateCard.lastChecked(stamp, now: now), AppStr.lastChecked(HelmDates.dayAndMinute(now)))
        XCTAssertEqual(AboutUpdateCard.lastChecked(stamp + 1, now: now), AppStr.neverChecked)
        XCTAssertEqual(AboutUpdateCard.lastChecked(0, now: now), AppStr.neverChecked)
    }

    func testIntervalsClockChangesAndCostFlags() {
        let start = 1_800_000_000
        for (feed, hours) in [(UpdateCheck.Channel.dev, 2), (.beta, 6), (.stable, 24)] {
            let schedule = UpdateSchedule(channel: feed)
            let due = Date(timeIntervalSince1970: Double(start + hours * 3600))
            XCTAssertFalse(schedule.due(lastCheck: start, now: due.addingTimeInterval(-1)))
            XCTAssertTrue(schedule.due(lastCheck: start, now: due))
            XCTAssertTrue(schedule.due(lastCheck: start, now: due.addingTimeInterval(86400)))
            XCTAssertTrue(schedule.due(lastCheck: .max, now: due))
            XCTAssertTrue(schedule.due(lastCheck: .min, now: due))
        }
        XCTAssertEqual(UpdateLink.reading(connected: false, expensive: false, constrained: false), .unknown)
        XCTAssertEqual(UpdateLink.reading(connected: true, expensive: true, constrained: false), .restricted)
        XCTAssertEqual(UpdateLink.reading(connected: true, expensive: false, constrained: true), .restricted)
        XCTAssertEqual(UpdateLink.reading(connected: true, expensive: false, constrained: false), .unrestricted)
        for automatic in [false, true] {
            let request = UpdateDownload(automatic: automatic).request(for: URL(fileURLWithPath: "/"))
            XCTAssertEqual(request.allowsExpensiveNetworkAccess, !automatic)
            XCTAssertEqual(request.allowsConstrainedNetworkAccess, !automatic)
        }
    }

    func testRedirectsKeepMeteringAndLimitAlsoCoversUnknownLength() throws {
        let policy = UpdateDownload(automatic: true)
        for host in ["release-assets.githubusercontent.com", "objects.githubusercontent.com"] {
            let url = try XCTUnwrap(URL(string: "https://\(host)/archive?asset=1"))
            let request = try XCTUnwrap(policy.redirect(to: url))
            XCTAssertEqual(request.url, url)
            XCTAssertFalse(request.allowsExpensiveNetworkAccess)
            XCTAssertFalse(request.allowsConstrainedNetworkAccess)
        }
        for address in ["http://objects.githubusercontent.com/zip",
                        "https://objects.githubusercontent.com.invalid/zip",
                        "https://objects.githubusercontent.com:8443/zip",
                        "https://user@objects.githubusercontent.com/zip",
                        "https://other.invalid/zip"] {
            XCTAssertNil(policy.redirect(to: try XCTUnwrap(URL(string: address))))
        }
        let limit = UpdateDownload.maximumAutomaticBytes
        XCTAssertEqual(limit, 256 * 1024 * 1024)
        XCTAssertTrue(policy.accepts(written: limit, expected: limit))
        XCTAssertTrue(policy.accepts(written: 1, expected: -1))
        XCTAssertFalse(policy.accepts(written: limit + 1, expected: -1))
        XCTAssertFalse(policy.accepts(written: 1, expected: limit + 1))
    }

    /// Runs the real URLSession delegate with a private test scheme. Neither
    /// case can reach GitHub, even if the configuration is ignored.
    private final class Fixture: URLProtocol, @unchecked Sendable {
        override class func canInit(with request: URLRequest) -> Bool { request.url?.scheme == "helm-fixture" }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let url = request.url!
            let size = url.path == "/large" ? UpdateDownload.maximumAutomaticBytes + 1 : 5
            let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                           headerFields: ["Content-Length": String(size)])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data("hello".utf8))
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}
    }

    func testRealDownloadDelegateReportsProgressAndRejectsOversize() async throws {
        let policy = UpdateDownload(automatic: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Fixture.self]
        var observed: Progress?
        let request = policy.request(for: try XCTUnwrap(URL(string: "helm-fixture://local/archive")))
        let result = try await policy.fetch(request, configuration: configuration) { observed = $0 }
        XCTAssertNotNil(observed)
        XCTAssertEqual(try Data(contentsOf: result.0.url), Data("hello".utf8))
        let large = policy.request(for: try XCTUnwrap(URL(string: "helm-fixture://local/large")))
        do {
            _ = try await policy.fetch(large, configuration: configuration) { _ in }
            XCTFail("Accepted an oversized transfer")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .dataLengthExceedsMaximum)
        }
    }

    private let store = AppSettings.store.over(InMemoryKeyValueStore())
    private let paths = AsyncStream<UpdateLink>.makeStream()
    private let keys = SealKeyCache(SealKeyProbe())
    private let reads = LockedCount()
    private let blocked = Locked(false)
    private let downloads = LockedCount()
    private let payload = Data("a local fixture, never an installer".utf8)

    private func service(download: UpdateService.Download? = nil) -> UpdateService {
        let now = Int(Date().timeIntervalSince1970)
        let manifest = UpdateManifest(
            schema: 2, repository: "rstrlnkv/Helm", commit: String(repeating: "a", count: 40),
            tag: "v0.12.0", platform: "macOS", bundleID: "com.helm.app",
            helperID: "com.helm.app.launchpad", signatureKind: "adhoc",
            version: "0.12.0", phase: .stable, build: 2188, asset: "Helm-0.12.0.zip",
            sha256: HexDigest.string(of: SHA256.hash(data: payload)),
            distribution: .init(revision: 1, issued: now - 60, expires: now + 600,
                                withdrawn: false, audience: [.stable, .beta, .dev]))
        let root = scratchDirectory("helm-update-transfer")
        let fallback: UpdateService.Download = { [downloads, payload] req in
            let file = root.appendingPathComponent("payload-\(downloads.next())")
            try payload.write(to: file)
            return (file, HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        return UpdateService(notices: FakeAutomationNotice(), store: store, feed: { [reads, blocked] req in
            reads.bump()
            let data = try JSONEncoder().encode(["sha": manifest.commit])
            let status = blocked.value ? 429 : 200
            return (data, HTTPURLResponse(url: req.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
        }, channelBacking: InMemoryKeyValueStore(),
        installed: .init(version: "0.12.0", build: 2187, phase: .beta, takesPublishedBuilds: true),
        handOver: { _, _, _, _ in XCTFail("No background handover") },
        download: download ?? fallback, guardOfDownloads: SettingGuard(keys: keys),
        paths: { [paths] in paths.stream }, readPage: { _ in [manifest] })
    }

    func testHTTPFailureOnlyOffersRetryWhileDecisionIsCurrent() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let file = scratchDirectory("helm-update-http-error").appendingPathComponent("payload")
        let service = service { [downloads] request in
            if downloads.next() == 2 {
                for await _ in gate.stream { break }
            }
            return (file, HTTPURLResponse(url: request.url!, statusCode: 503, httpVersion: nil, headerFields: nil)!)
        }
        service.checkNow()
        await waitUntil("initial offer") { service.available != nil }
        let offer = try XCTUnwrap(service.available)
        service.downloadAndInstall(offer)
        await waitUntil("current offer can retry") { service.installState == .failed }
        XCTAssertEqual(service.available, offer)

        service.downloadAndInstall(offer)
        await waitUntil("second request in flight") { self.downloads.value == 2 }
        var withdrawn = try XCTUnwrap(offer.manifest)
        let decision = try XCTUnwrap(withdrawn.distribution)
        withdrawn.distribution = .init(revision: decision.revision + 1, issued: decision.issued,
                                       expires: decision.expires, withdrawn: true, audience: decision.audience)
        XCTAssertFalse(withdrawn.current(in: store))
        gate.continuation.finish()
        await waitUntil("failed response processed") { service.installState != .downloading }
        XCTAssertNil(service.available)
        XCTAssertEqual(service.installState, .idle)
        XCTAssertEqual(service.note, .checkFailed)
    }

    func testMeteringCancellationResumeAndLateAnswer() async throws {
        let file = scratchDirectory("helm-update-paused").appendingPathComponent("cached")
        let old = file.appendingPathExtension("late")
        let gate = AsyncStream<Void>.makeStream()
        let service = service { [downloads, payload] req in
            XCTAssertFalse(req.allowsExpensiveNetworkAccess)
            XCTAssertFalse(req.allowsConstrainedNetworkAccess)
            let first = downloads.next() == 1
            if first {
                for await _ in gate.stream { break }
                XCTAssertTrue(Task.isCancelled)
            }
            let target = first ? old : file
            try payload.write(to: target)
            return (target, HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        service.checkNow()
        await waitUntil("notification only") { service.available != nil }
        XCTAssertEqual(downloads.value, 0)
        service.setAutomaticDownloads(true)
        await waitUntil("no path reading") { service.waitingForNetwork }
        paths.continuation.yield(.restricted)
        await waitUntil("metered") { service.link == .restricted }
        XCTAssertEqual(downloads.value, 0)
        paths.continuation.yield(.unrestricted)
        await waitUntil("automatic transfer") { self.downloads.value == 1 }
        paths.continuation.yield(.restricted)
        await waitUntil("suspended") { service.waitingForNetwork }
        paths.continuation.yield(.unrestricted)
        await waitUntil("verified and waiting for consent") { service.downloaded && service.installState == .idle }
        XCTAssertEqual(downloads.value, 2)
        XCTAssertEqual(reads.value, 6, "list and commit, then fresh release and commit on each attempt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        try Data("changed".utf8).write(to: file)
        service.downloadAndInstall(try XCTUnwrap(service.available))
        await waitUntil("rehash before install") { service.installState == .digestMismatch && !service.checking }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(downloads.value, 2)
        service.stopChecking()
    }

    func testCancelPreventsBackgroundRestartButManualChoiceSurvivesRestrictedPath() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let service = service { [downloads] req in
            if downloads.next() == 1 {
                for await _ in gate.stream { break }
                XCTAssertTrue(Task.isCancelled)
            } else {
                XCTAssertTrue(req.allowsExpensiveNetworkAccess)
                XCTAssertTrue(req.allowsConstrainedNetworkAccess)
            }
            throw URLError(.cancelled)
        }
        service.setAutomaticDownloads(true)
        service.checkNow()
        paths.continuation.yield(.unrestricted)
        await waitUntil("automatic transfer") { self.downloads.value == 1 }
        service.cancelDownload()
        paths.continuation.yield(.restricted)
        paths.continuation.yield(.unrestricted)
        service.checkNow()
        await waitUntil("same offer") { self.reads.value >= 6 && !service.checking }
        XCTAssertEqual(downloads.value, 1)
        paths.continuation.yield(.restricted)
        await waitUntil("manual only") { service.link == .restricted }
        service.downloadAndInstall(try XCTUnwrap(service.available))
        await waitUntil("manual attempt") { service.installState == .failed }
        XCTAssertEqual(downloads.value, 2)
        service.stopChecking()
    }

    func testFlappingPathHasBoundedRestartsWithoutBlockingManualChoice() async throws {
        let service = service { [downloads] _ in
            downloads.bump()
            throw URLError(.networkConnectionLost)
        }
        service.setAutomaticDownloads(true)
        service.checkNow()
        for attempt in 1 ... 3 {
            paths.continuation.yield(.unrestricted)
            await waitUntil("attempt") { self.downloads.value == attempt && service.installState == .idle }
            paths.continuation.yield(.restricted)
            await waitUntil("restricted") { service.link == .restricted }
        }
        paths.continuation.yield(.unrestricted)
        await waitUntil("flapping stopped") { service.link == .unrestricted }
        await grace()
        XCTAssertEqual(downloads.value, 3)
        service.downloadAndInstall(try XCTUnwrap(service.available))
        await waitUntil("manual attempt") { self.downloads.value == 4 && service.installState == .failed }
        service.stopChecking()
    }

    func testLossOfNetworkSignalRejectsLateCompletion() async {
        let late = Locked<CheckedContinuation<Void, Never>?>(nil)
        let file = scratchDirectory("helm-update-late").appendingPathComponent("late")
        let finished = Locked(false)
        let service = service { [payload] request in
            await withCheckedContinuation { late.value = $0 }
            XCTAssertTrue(Task.isCancelled)
            try payload.write(to: file)
            finished.value = true
            return (file, HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
        service.setAutomaticDownloads(true)
        service.checkNow()
        paths.continuation.yield(.unrestricted)
        await waitUntil("transfer running") { late.value != nil }
        paths.continuation.finish()
        await waitUntil("signal lost") { service.link == .unknown && service.waitingForNetwork }
        late.value?.resume()
        await waitUntil("stale file discarded") { finished.value && !FileManager.default.fileExists(atPath: file.path) }
        XCTAssertFalse(service.downloaded)
        XCTAssertEqual(service.installState, .idle)
        service.stopChecking()
    }

    func testDisabledChecksAndRateLimitStillAllowManualChecks() async {
        let service = service()
        service.setAutomaticChecks(false)
        service.checkOnLaunch()
        await grace()
        XCTAssertEqual(reads.value, 0)
        blocked.value = true
        service.setAutomaticChecks(true)
        service.checkOnLaunch()
        await waitUntil("rate limited") { self.reads.value == 1 }
        await grace()
        service.checkOnLaunch()
        await grace()
        XCTAssertEqual(reads.value, 1)
        blocked.value = false
        service.checkNow()
        await waitUntil("manual check") { service.available != nil }
        XCTAssertEqual(reads.value, 3)
    }

    func testChangingModeAndFeedDiscardsCacheAndBrokenConsentNeverRestores() async {
        let service = service()
        service.checkNow()
        service.setAutomaticDownloads(true)
        paths.continuation.yield(.unrestricted)
        await waitUntil("prepared") { service.downloaded }
        service.setAutomaticChecks(false)
        XCTAssertFalse(service.downloaded)
        service.setAutomaticChecks(true)
        await waitUntil("prepared again") { service.downloaded }
        service.setChannel(.dev)
        XCTAssertFalse(service.downloaded)
        XCTAssertFalse(service.automaticDownloads)
        service.stopChecking()

        store.set("broken", for: "automaticUpdateDownload")
        let other = self.service()
        other.startChecking()
        await waitUntil("bad seal") { other.downloadSettingUnavailable }
        XCTAssertFalse(other.automaticDownloads)
        other.stopChecking()
    }
}
