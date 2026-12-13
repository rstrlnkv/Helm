import XCTest
@testable import HelmRuntime

final class UpdatePromotionTests: XCTestCase {
    func testSubscriptions() {
        XCTAssertEqual(UpdateCheck.Channel.allCases.map(\.rawValue), ["stable", "beta", "dev"])
        XCTAssertEqual(UpdateCheck.Channel.stored("stable").rawValue, "stable")
        XCTAssertFalse(UpdateCheck.Channel.beta.endpoint(repo: "rstrlnkv/Helm").contains("/latest"))
    }
}

extension UpdatePromotionTests {
    private func release(_ phase: UpdateCheck.Channel = .stable, _ build: Int = 2188,
                         _ version: String = "0.12.0", tag: String? = nil) -> UpdateManifest {
        let suffix = phase == .stable ? "" : "-\(phase == .dev ? "alpha" : "beta").\(build)"
        return UpdateManifest(schema: 1, repository: "rstrlnkv/Helm", commit: String(repeating: "a", count: 40),
                              tag: tag ?? "v" + version + suffix, platform: "macOS", bundleID: "com.helm.app",
                              helperID: "com.helm.app.launchpad", signatureKind: "adhoc",
                              version: version, phase: phase, build: build, asset: "Helm-\(version).zip",
                              sha256: String(repeating: "f", count: 64))
    }

    func testHigherPlatformBuildAndSemanticPromotionAreBothRequired() {
        let stable = release()
        XCTAssertTrue(stable.eligible(over: "0.12.0", build: 2187, phase: .beta, feed: .beta))
        XCTAssertTrue(stable.eligible(over: "0.11.1", build: 1622, phase: .stable, feed: .stable))
        XCTAssertFalse(stable.eligible(over: "0.12.0", build: 2187, phase: .stable, feed: .stable))
        XCTAssertFalse(stable.eligible(over: "0.13.0", build: 2187, phase: .beta, feed: .beta))
        for n in [2188, 2189, nil, 0] as [Int?] {
            XCTAssertFalse(stable.eligible(over: "0.12.0", build: n, phase: .beta, feed: .beta))
        }
        for tag in ["v0.12.1.BETA.2186", "v0.12.1-beta.2186"] {
            XCTAssertFalse(release(.beta, 2186, "0.12.1", tag: tag)
                .eligible(over: "0.12.0", build: 2187, phase: .beta, feed: .dev))
        }
        for tag in ["v0.12.0.DEV.2189", "v0.12.0-alpha.2189"] {
            XCTAssertFalse(release(.dev, 2189, tag: tag)
                .eligible(over: "0.12.0", build: 2187, phase: .beta, feed: .dev))
        }
        XCTAssertFalse(release(.beta, 2189).eligible(over: "0.12.0", build: 2188, phase: .stable, feed: .beta))
        XCTAssertTrue(release(.beta, 2190, "0.12.1").eligible(over: "0.12.0", build: 2188, phase: .stable, feed: .beta))
        XCTAssertTrue(stable.newer(than: release(.beta, 2187)))
    }

    func testSubscriptionMatrix() {
        for feed in UpdateCheck.Channel.allCases {
            for phase in UpdateCheck.Channel.allCases {
                let allowed = phase == .stable || feed == .dev || (phase == .beta && feed == .beta)
                XCTAssertEqual(release(phase).eligible(over: "0.12.0", build: 2181, phase: .dev, feed: feed), allowed)
            }
        }
    }

    func testUntrustedOrBrokenRecordsCannotHideAValidRelease() throws {
        let m = release()
        let bytes = try JSONEncoder().encode(m)
        let notes = "sha256 \(m.asset) \(m.sha256)\nhelm-update-v1 \(bytes.base64EncodedString()) AQ=="
        let asset = ["name": m.asset, "browser_download_url": m.download, "digest": "sha256:" + m.sha256]
        let row: [String: Any] = ["tag_name": m.tag, "html_url": m.page, "draft": false,
                                  "prerelease": false, "body": notes, "assets": [asset]]
        var rows: [Any] = [NSNull(), ["tag_name": "v0.13.0"], row]
        let defects: [String: Any] = ["draft": true, "prerelease": true, "tag_name": "v0.13.0",
                                     "html_url": "https://example.invalid", "assets": [],
                                     "body": notes + "\n" + notes]
        for (key, value) in defects {
            var broken = row
            broken[key] = value
            rows.append(broken)
        }
        let data = try JSONSerialization.data(withJSONObject: rows)
        XCTAssertEqual(try UpdateCheck.manifests(data) { $0 == bytes && $1 == Data([1]) }, [m])
        var windows = row
        windows["body"] = "Release notes\r\n" + notes.replacingOccurrences(of: "\n", with: "\r\n")
        let windowsData = try JSONSerialization.data(withJSONObject: [windows])
        XCTAssertEqual(try UpdateCheck.manifests(windowsData) { $0 == bytes && $1 == Data([1]) }, [m])
        XCTAssertTrue(try UpdateCheck.manifests(windowsData) { _, _ in false }.isEmpty)
        XCTAssertTrue(try UpdateCheck.manifests(data, publicKey: Data(repeating: 0, count: 32)).isEmpty)
        XCTAssertThrowsError(try UpdateCheck.manifests(Data("{}".utf8), publicKey: Data()))
    }
}

extension UpdatePromotionTests {
    func testPublisherVerificationWithRFC8032Section71VectorOne() throws {
        func bytes(_ value: String) throws -> Data {
            var result = Data()
            var raw = value[...]
            while !raw.isEmpty {
                result.append(try XCTUnwrap(UInt8(raw.prefix(2), radix: 16)))
                raw = raw.dropFirst(2)
            }
            return result
        }
        let key = try bytes("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
        let signature = try bytes("e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155"
                                + "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b")
        XCTAssertTrue(UpdateManifest.verify(Data(), signature: signature, publicKey: key))
        XCTAssertFalse(UpdateManifest.verify(Data([1]), signature: signature, publicKey: key))
    }
}

extension UpdatePromotionTests {
    @MainActor
    func testDistributionRevisionSurvivesRestartAndCannotRewritePayload() throws {
        let disk = InMemoryKeyValueStore()
        func store() -> NamespacedStore { NamespacedStore(namespace: "fixture", backing: disk) }
        func decision(_ revision: Int, withdrawn: Bool = false, hash: String = "f",
                      audience: [UpdateCheck.Channel] = [.stable, .beta, .dev]) -> UpdateManifest {
            let m = release()
            return UpdateManifest(schema: 2, repository: m.repository, commit: m.commit, tag: m.tag,
                platform: m.platform, bundleID: m.bundleID, helperID: m.helperID,
                signatureKind: m.signatureKind, version: m.version, phase: m.phase, build: m.build,
                asset: m.asset, sha256: String(repeating: hash, count: 64),
                distribution: .init(revision: revision, issued: 100, expires: 200,
                                    withdrawn: withdrawn, audience: audience))
        }
        XCTAssertFalse(decision(1).current(in: store(), now: 99))
        XCTAssertFalse(decision(1, audience: [.beta]).current(in: store(), now: 101))
        XCTAssertTrue(decision(1).current(in: store(), now: 100))
        XCTAssertTrue(decision(1).current(in: store(), now: 199))
        XCTAssertFalse(decision(1).current(in: store(), now: 200))
        XCTAssertFalse(decision(2, hash: "a").current(in: store(), now: 120))
        XCTAssertFalse(decision(2, withdrawn: true).current(in: store(), now: 120))
        XCTAssertFalse(decision(1).current(in: store(), now: 130))
        XCTAssertFalse(decision(2).current(in: store(), now: 140))
        XCTAssertTrue(decision(3).current(in: store(), now: 150))
    }
}
