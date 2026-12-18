import AppKit
import CryptoKit
import SwiftUI
import XCTest
import HelmTestSupport
import HelmUI
@testable import HelmApp
@testable import HelmRuntime

@MainActor
final class UpdateDeliveryTests: XCTestCase {
    private func installed(at root: URL) throws -> UpdateService.Installed {
        let location = root.appendingPathComponent("Helm.app")
        let contents = location.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let fields = ["CFBundleIdentifier": "com.helm.app", "CFBundleShortVersionString": "0.12.0",
                      "CFBundleVersion": "2187", "HelmChannel": "BETA"]
        try (fields as NSDictionary).write(to: contents.appendingPathComponent("Info.plist"))
        return .init(version: "0.12.0", build: 2187, phase: .beta, takesPublishedBuilds: true, location: location)
    }

    private func publisherPin() throws -> Data {
        let url = RepoSource.root.appendingPathComponent("Resources/HelmApp/Info.plist")
        let info = try XCTUnwrap(PropertyListFile.dictionary(atPath: url.path))
        let encoded = try XCTUnwrap(info["HelmUpdatePublicKey"] as? String)
        return try XCTUnwrap(Data(base64Encoded: encoded))
    }

    func testReleasePlistPinsTheApprovedPublisher() throws {
        let raw = try publisherPin()
        let key = try Curve25519.Signing.PublicKey(rawRepresentation: raw)
        let fingerprint = HexDigest.string(of: SHA256.hash(data: key.rawRepresentation))
        XCTAssertEqual(fingerprint, "7d164cd84c846dd2d21c14fc86812f1aadd14c700b565048ddd1f1fd9d9b6619")
        XCTAssertFalse(UpdateManifest.verify(Data(), signature: Data(repeating: 0, count: 64), publicKey: raw))
    }

    func testMissingPublisherPinFailsWithoutOfferingLegacyNotes() async {
        XCTAssertNil(Bundle.main.object(forInfoDictionaryKey: "HelmUpdatePublicKey"))
        let backing = InMemoryKeyValueStore()
        let store = AppSettings.store.over(InMemoryKeyValueStore())
        let service = UpdateService(notices: FakeAutomationNotice(), store: store, feed: { req in
            let row = ["tag_name": "v0.12.1", "body": "sha256 Helm-0.12.1.zip " + String(repeating: "a", count: 64)]
            return (try JSONEncoder().encode([row]),
                    HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, channelBacking: backing, installed: .init(version: "0.12.0", build: 2187, phase: .beta))
        service.checkNow()
        await waitUntil("unconfigured publisher") { service.note == .checkFailed }
        XCTAssertNil(service.available)
        XCTAssertNil(store.object(UpdateService.lastCheckKey))
        XCTAssertTrue(backing.raw.isEmpty)
    }

    func testRecheckAtHandoverRejectsChangesOnDisk() throws {
        let local = try installed(at: scratchDirectory("helm-installed"))
        XCTAssertTrue(local.matchesDisk())
        let plist = local.location.appendingPathComponent("Contents/Info.plist")
        let original = try XCTUnwrap(PropertyListFile.infoPlist(ofBundleAt: local.location))
        for (field, value) in ["CFBundleIdentifier": "com.helm.app.dev", "HelmChannel": "STABLE",
                               "CFBundleVersion": "2188", "CFBundleShortVersionString": "0.12.1"] {
            var changed = original
            changed[field] = value
            try (changed as NSDictionary).write(to: plist)
            XCTAssertFalse(local.matchesDisk(), field)
        }
    }

    /// Bind the owner's test proof to the exact fixture without producing
    /// a signature that authorizes distribution. Never accept this in Helm.
    private nonisolated static func challenge(_ bytes: Data) -> Data {
        let digest = HexDigest.string(of: SHA256.hash(data: bytes))
        return Data("HELM-TEST-ONLY-v1 \(digest)\n".utf8)
    }

    func testOfferRequiresConsentAndStopsAtRecordedHandover() async throws {
        let scratch = scratchDirectory("helm-delivery")
        let local = try installed(at: scratch)
        let source = ProcessInfo.processInfo.environment["HELM_UPDATE_FIXTURES"].map { URL(fileURLWithPath: $0) }
        let m = UpdateManifest(schema: 1, repository: "rstrlnkv/Helm",
                               commit: "bc87a5495ee821137d14238e93badd683145c764", tag: "v0.12.0",
                               platform: "macOS", bundleID: "com.helm.app", helperID: "com.helm.app.launchpad",
                               signatureKind: "adhoc", version: "0.12.0", phase: .stable, build: 2188,
                               asset: "Helm-0.12.0.zip",
                               sha256: "b30e7729e93ae6b9a5749f8ee05e21638ac8946d32245702c01200956751fd92")
        let bytes = try source.map { try Data(contentsOf: $0.appendingPathComponent("stable.json")) } ?? JSONEncoder().encode(m)
        let pin = try publisherPin()
        let proof = try ProcessInfo.processInfo.environment["HELM_UPDATE_TEST_PROOF"].map {
            try Data(contentsOf: URL(fileURLWithPath: $0))
        }
        let signature = proof ?? Data([1])
        if let proof {
            let input = Self.challenge(bytes)
            guard UpdateManifest.verify(input, signature: proof, publicKey: pin) else {
                return XCTFail("Publisher proof does not match the pinned key and fixture")
            }
            XCTAssertFalse(UpdateManifest.verify(Self.challenge(bytes + Data([0])), signature: proof, publicKey: pin))
            XCTAssertFalse(UpdateManifest.verify(bytes, signature: proof, publicKey: pin))
            var damaged = proof
            damaged[0] ^= 1
            XCTAssertFalse(UpdateManifest.verify(input, signature: damaged, publicKey: pin))
            print("Verified domain-separated publisher proof for \(m.tag) with the app pin")
        }
        let row: [String: Any] = ["tag_name": m.tag, "html_url": m.page, "draft": false, "prerelease": false,
            "body": "sha256 \(m.asset) \(m.sha256)\nhelm-update-v1 \(bytes.base64EncodedString()) \(signature.base64EncodedString())",
            "assets": [["name": m.asset, "digest": "sha256:" + m.sha256, "browser_download_url": m.download]]]
        let list = try JSONSerialization.data(withJSONObject: [row])
        XCTAssertTrue(try UpdateCheck.manifests(list, publicKey: pin).isEmpty,
                      "The production reader must reject any fixture proof")
        let store = AppSettings.store.over(InMemoryKeyValueStore())
        let backing = InMemoryKeyValueStore()
        backing.set("beta", forKey: "updateChannel")
        let downloads = LockedCount()
        let recorded = LockedCount()
        let service = UpdateService(notices: FakeAutomationNotice(), store: store, feed: { req in
            let url = req.url!
            let data = url.path.contains("/commits/") ? try JSONEncoder().encode(["sha": m.commit]) : list
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, channelBacking: backing, installed: local, handOver: { app, destination, _, tag in
            XCTAssertEqual(destination, local.location.path)
            XCTAssertEqual(tag, m.tag)
            XCTAssertEqual(Installer.identifier(ofBundleAt: app), m.bundleID)
            XCTAssertTrue(local.matchesDisk())
            recorded.bump()
            throw CancellationError() // Staging stays responsible for cleanup.
        }, download: { req in
            downloads.bump()
            guard let source, req.url?.absoluteString == m.download else { throw URLError(.badURL) }
            let copy = scratch.appendingPathComponent("payload.zip")
            try FileManager.default.copyItem(at: source.appendingPathComponent("stable/" + m.asset), to: copy)
            return (copy, HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, readPage: { data in
            try UpdateCheck.manifests(data) { message, sig in
                guard message == bytes else { return false }
                if proof == nil { return sig == Data([1]) }
                return UpdateManifest.verify(Self.challenge(message), signature: sig, publicKey: pin)
            }
        })
        service.checkNow()
        await waitUntil("authenticated fixture") { service.available?.manifest == m }
        let offer = try XCTUnwrap(service.available)
        XCTAssertEqual(downloads.value, 0)
        if let source {
            try render(service, at: source)
        }
        service.later()
        service.downloadAndInstall(offer)
        XCTAssertEqual(service.installState, .idle)
        XCTAssertEqual(downloads.value, 0)
        if source != nil {
            service.checkNow()
            await waitUntil("new offer") { service.available?.manifest == m }
            service.downloadAndInstall(try XCTUnwrap(service.available))
            await waitUntil("recorded handover", within: .seconds(15)) { recorded.value == 1 }
            XCTAssertEqual(downloads.value, 1)
            XCTAssertTrue(local.matchesDisk())
            XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.appendingPathComponent("payload.zip").path))
        }
        XCTAssertEqual(backing.object(forKey: "updateChannel") as? String, "beta")
    }

    private func render(_ service: UpdateService, at root: URL) throws {
        let previous = AppLanguage.override
        defer { AppLanguage.override = previous }
        for language in AppLanguage.allCases {
            AppLanguage.override = language
            let view = AboutUpdateCard(updater: service)
            let host = NSHostingView(rootView: view.frame(width: 380).padding(12)
                .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light))
            host.frame = NSRect(origin: .zero, size: host.fittingSize)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
            try png.write(to: root.appendingPathComponent("offer-\(language.rawValue).png"))
        }
    }
}

extension UpdateDeliveryTests {
    func testWithdrawalAfterConsentStopsDownloadAndRejectsReplay() async throws {
        let local = try installed(at: scratchDirectory("withdrawn-release"))
        let key = Curve25519.Signing.PrivateKey()
        let pin = key.publicKey.rawRepresentation
        let now = Int(Date().timeIntervalSince1970)
        let hash = String(repeating: "a", count: 64)
        let commit = String(repeating: "c", count: 40)
        func record(_ revision: Int, withdrawn: Bool) throws -> Data {
            let payload: [String: Any] = [
                "schema": 2, "repository": "rstrlnkv/Helm", "commit": commit, "tag": "v0.12.0",
                "platform": "macOS", "bundleID": "com.helm.app", "helperID": "com.helm.app.launchpad",
                "signatureKind": "adhoc", "version": "0.12.0", "phase": "stable", "build": 2188,
                "asset": "Helm-0.12.0.zip", "sha256": hash,
                "distribution": ["revision": revision, "issued": now - 60, "expires": now + 600,
                                 "withdrawn": withdrawn, "audience": ["stable", "beta", "dev"]] as [String: Any]]
            let message = try JSONSerialization.data(withJSONObject: payload)
            let signature = try key.signature(for: message).base64EncodedString()
            let row: [String: Any] = ["tag_name": "v0.12.0", "draft": false, "prerelease": false,
                "html_url": "https://github.com/rstrlnkv/Helm/releases/tag/v0.12.0",
                "body": "sha256 Helm-0.12.0.zip \(hash)\nhelm-update-v2 \(message.base64EncodedString()) \(signature)",
                "assets": [["name": "Helm-0.12.0.zip", "digest": "sha256:" + hash,
                            "browser_download_url": "https://github.com/rstrlnkv/Helm/releases/download/v0.12.0/Helm-0.12.0.zip"]]]
            return try JSONSerialization.data(withJSONObject: row)
        }
        let active = Data([91]) + (try record(1, withdrawn: false)) + Data([93])
        let removed = try record(2, withdrawn: true)
        let downloads = LockedCount()
        let commits = LockedCount()
        let releaseCommit = Locked(false)
        let store = AppSettings.store.over(InMemoryKeyValueStore())
        let service = UpdateService(notices: FakeAutomationNotice(), store: store,
                                    feed: { req in
            let url = req.url!
            if url.path.contains("/commits/"), commits.next() == 2 {
                await waitUntilReached("release the in-flight tag response") { releaseCommit.value }
            }
            let bytes = url.path.contains("/commits/") ? try JSONEncoder().encode(["sha": commit])
                : url.path.contains("/releases/tags/") ? removed : active
            return (bytes, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, channelBacking: InMemoryKeyValueStore(), installed: local, download: { _ in
            downloads.bump()
            throw URLError(.badURL)
        }, readPage: { try UpdateCheck.manifests($0, publicKey: pin) })
        service.checkNow()
        await waitUntil("signed offer") { service.available != nil }
        let stale = try XCTUnwrap(service.available)
        service.checkNow()
        await waitUntil("tag check in flight") { commits.value == 2 }
        service.downloadAndInstall(stale)
        await waitUntil("withdrawal") { service.installState != .downloading }
        XCTAssertNil(service.available, "A withdrawn offer must not expose Retry or Download")
        XCTAssertEqual(service.installState, .idle)
        XCTAssertEqual(service.note, .checkFailed)
        service.downloadAndInstall(stale)
        XCTAssertEqual(service.installState, .idle)
        releaseCommit.value = true
        await waitUntil("late tag response processed") { !service.checking }
        XCTAssertNil(service.available, "A late tag response must not restore a withdrawn offer")
        let replay = UpdateService(notices: FakeAutomationNotice(), store: store, feed: { req in
            let url = req.url!
            let bytes = url.path.contains("/commits/") ? try JSONEncoder().encode(["sha": commit]) : active
            return (bytes, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }, channelBacking: InMemoryKeyValueStore(), installed: local,
           readPage: { try UpdateCheck.manifests($0, publicKey: pin) })
        replay.checkNow()
        await waitUntil("old revision refused after recreation") { replay.note == .upToDate }
        XCTAssertNil(replay.available)
        XCTAssertEqual(downloads.value, 0)
    }
}
