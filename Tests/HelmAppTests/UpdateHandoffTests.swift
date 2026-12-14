import XCTest
@testable import HelmApp
@testable import HelmRuntime
import HelmTestSupport

@MainActor
final class UpdateHandoffTests: XCTestCase {
    private func stable(_ version: String = "0.12.0", build: Int = 2188) -> UpdateManifest {
        UpdateManifest(schema: 1, repository: "rstrlnkv/Helm",
                       commit: "bc87a5495ee821137d14238e93badd683145c764", tag: "v" + version,
                       platform: "macOS", bundleID: "com.helm.app", helperID: "com.helm.app.launchpad",
                       signatureKind: "adhoc", version: version, phase: .stable, build: build,
                       asset: "Helm-\(version).zip",
                       sha256: "b30e7729e93ae6b9a5749f8ee05e21638ac8946d32245702c01200956751fd92")
    }

    func testPaginationRejectsWrongCommitAndPreservesBetaUntilAndAfterDecline() async {
        let backing = InMemoryKeyValueStore()
        backing.set("beta", forKey: "updateChannel")
        let good = stable(), bad = stable("0.12.1", build: 2189)
        let service = UpdateService(notices: FakeAutomationNotice(), store: AppSettings.store.over(InMemoryKeyValueStore()),
                                    feed: { req in
            let url = req.url!
            var headers = [String: String]()
            let bytes: Data
            if url.path.contains("/commits/") {
                bytes = try JSONEncoder().encode(["sha": url.lastPathComponent == good.tag ? good.commit : "bad"])
            } else if url.query?.contains("page=2") == true {
                bytes = Data([2])
            } else {
                headers["Link"] = "<https://example.invalid/>; rel=\"next\""
                bytes = Data([1])
            }
            return (bytes, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: headers)!)
        }, channelBacking: backing, installed: .init(version: "0.12.0", build: 2187, phase: .beta),
                                    readPage: { $0 == Data([2]) ? [good] : [bad] })
        service.checkNow()
        await waitUntil("stable offer") { service.available?.manifest == good }
        XCTAssertEqual(service.installState, .idle)
        XCTAssertEqual(service.channel, .beta)
        service.later()
        XCTAssertNil(service.available)
        XCTAssertEqual(backing.object(forKey: "updateChannel") as? String, "beta")
    }

    func testUnsignedPayloadCannotReachTheSwap() throws {
        let app = scratchDirectory("helm-unsigned").appendingPathComponent("Helm.app")
        let helper = app.appendingPathComponent("Contents/Helpers/Helm Launchpad.app")
        let m = stable()
        for (root, id) in [(app, m.bundleID), (helper, m.helperID)] {
            let path = root.appendingPathComponent("Contents")
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
            let fields = ["CFBundleIdentifier": id, "HelmParentBundleID": m.bundleID, "HelmChannel": "STABLE",
                          "CFBundleShortVersionString": m.version, "CFBundleVersion": String(m.build)]
            try (fields as NSDictionary).write(to: path.appendingPathComponent("Info.plist"))
        }
        XCTAssertFalse(Installer.verifies(app, against: m))
    }
}

extension UpdateHandoffTests {
    /// The default path always tests rejection. Supply local unsigned manifest
    /// fixtures and copies of existing ZIPs to exercise the real staging path.
    func testStableRequiresMatchingArchiveAndBundle() async throws {
        let m = stable()
        let scratch = scratchDirectory("helm-update-replay")
        let mismatch = scratch.appendingPathComponent("wrong.zip")
        try Data("wrong payload".utf8).write(to: mismatch)
        XCTAssertFalse(ReleaseDigest.matches(fileAt: mismatch, expected: m.sha256))
        if let source = ProcessInfo.processInfo.environment["HELM_UPDATE_FIXTURES"] {
            let root = URL(fileURLWithPath: source)
            for name in ["stable", "beta"] {
                let data = try Data(contentsOf: root.appendingPathComponent(name + ".json"))
                let payload = try JSONDecoder().decode(UpdateManifest.self, from: data)
                let original = root.appendingPathComponent(name + "/" + payload.asset)
                XCTAssertEqual(ReleaseDigest.matches(fileAt: original, expected: m.sha256), name == "stable")
                XCTAssertTrue(ReleaseDigest.matches(fileAt: original, expected: payload.sha256))
                XCTAssertTrue(payload.eligible(over: "0.12.0", build: 2181, phase: .dev, feed: .beta))
                let copy = scratch.appendingPathComponent(name + ".zip")
                try FileManager.default.copyItem(at: original, to: copy)
                enum Stop: Error { case recorded }
                do {
                    try await Installer.installZip(at: copy, expectedVersion: payload.tag,
                                                   installedID: m.bundleID, installPath: scratch.appendingPathComponent("Helm.app").path,
                                                   manifest: payload) { app, _, _, _ in
                        XCTAssertEqual(Installer.verifies(app, against: m), name == "stable")
                        throw Stop.recorded
                    }
                    XCTFail("Unexpected successful swap")
                } catch Stop.recorded {
                    print("Validated staged payload \(payload.tag) build \(payload.build)")
                }
            }
        }
    }
}

extension UpdateHandoffTests {
    private actor Pause {
        private var waiter: CheckedContinuation<Void, Never>?
        nonisolated let count = LockedCount()
        func hold() async {
            count.bump()
            await withCheckedContinuation { waiter = $0 }
        }
        func resume() { waiter?.resume() }
    }

    func testInvalidDownloadNeverInstallsAnAlternativeOrSurvivesAFeedSwitch() async throws {
        for switchFeed in [false, true] {
            let pause = Pause()
            let file = scratchDirectory("helm-zip").appendingPathComponent("wrong.zip")
            try Data([0]).write(to: file)
            let backing = InMemoryKeyValueStore()
            backing.set("beta", forKey: "updateChannel")
            let fallback = stable()
            let top = UpdateManifest(schema: 1, repository: fallback.repository, commit: fallback.commit,
                                     tag: "v0.12.1", platform: "macOS", bundleID: fallback.bundleID,
                                     helperID: fallback.helperID, signatureKind: "adhoc",
                                     version: "0.12.1", phase: .stable, build: 2189, asset: "Helm-0.12.1.zip",
                                     sha256: String(repeating: "a", count: 64))
            let service = UpdateService(notices: FakeAutomationNotice(), store: AppSettings.store.over(InMemoryKeyValueStore()),
                                        feed: { req in
                let bytes = try JSONEncoder().encode(["sha": top.commit])
                return (bytes, HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }, channelBacking: backing, installed: .init(version: "0.12.0", build: 2187, phase: .beta, takesPublishedBuilds: true),
                                        download: { req in
                await pause.hold()
                return (file, HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }, readPage: { _ in [fallback, top] })
            service.checkNow()
            await waitUntil("higher version") { service.available?.manifest == top }
            XCTAssertEqual(pause.count.value, 0)
            let offer = try XCTUnwrap(service.available)
            service.downloadAndInstall(offer)
            service.downloadAndInstall(offer)
            await waitUntil("one download") { pause.count.value == 1 }
            if switchFeed {
                service.setChannel(.stable)
                await waitUntil("same offer on a new feed") { service.available?.manifest == top }
            }
            await pause.resume()
            await waitUntil("no automatic retry") { service.installState == .idle }
            // The new channel can be idle before the cancelled transport
            // delivers its last file. Wait for disposal, not a UI transition.
            await waitUntil("late archive disposed") { !FileManager.default.fileExists(atPath: file.path) }
            XCTAssertEqual(service.available?.manifest, switchFeed ? top : fallback)
            XCTAssertEqual(pause.count.value, 1)
            XCTAssertEqual(service.channel, switchFeed ? .stable : .beta)
            XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        }
    }
}
