// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Helm

import XCTest
@testable import HelmApp
@testable import HelmRuntime

final class SemVerBackportTests: XCTestCase {
    private let alpha = "v0.12.0-alpha.2182"
    private let beta = "v0.12.0-beta.2183"
    private let dotted = "v0.12.0.DEV.2181"

    private func release(_ tag: String, prerelease: Bool = true, draft: Bool = false) -> [String: Any] {
        ["tag_name": tag, "html_url": "https://example.com/helm", "prerelease": prerelease, "draft": draft]
    }

    private func list(_ releases: [[String: Any]], build: Int? = 2181, packaged: String? = "DEV",
                      version: String = "0.12.0", feed: UpdateCheck.Channel = .dev) throws -> String? {
        let bytes = try JSONSerialization.data(withJSONObject: releases)
        let result = UpdateCheck.evaluateList(statusCode: 200, data: bytes, currentVersion: version,
                                              currentBuild: build, channel: feed, packagedChannel: packaged)
        guard case let .available(offer) = result else { return nil }
        return offer.version
    }

    func testDottedAndCanonicalOffersUseTheInstalledBuild() throws {
        for releases in [[release(alpha), release(dotted)], [release(dotted), release(alpha)]] {
            XCTAssertEqual(try list(releases), alpha)
            XCTAssertNil(try list(releases, build: 2182))
        }
        XCTAssertEqual(try list([release(dotted)], build: 2180), dotted)
        XCTAssertNil(try list([release(dotted)]))
        XCTAssertNil(try list([release(alpha)], build: nil))
        XCTAssertNil(try list([release("v0.13.0-alpha.2180")]))
        XCTAssertNil(try list([release(alpha)], version: "0.13.0"))
    }

    func testMalformedCanonicalInputCannotHideALegacyOffer() throws {
        let malformed = ["v00.13.0-alpha.2", "v0.13.0-alpha.02", "v0.13.0-alpha.0",
                         "v0.13.0-beta.١", "v0.13.0-beta.2+abi", "v0.13.0-alpha.2.extra",
                         "V0.13.0-alpha.2", "0.13.0-alpha.2", "v0.13.0-ALPHA.2",
                         "v0.13.0-beta.99999999999999999999999999"]
        for tag in malformed {
            XCTAssertNil(UpdateVersion.canonicalPrerelease(tag), tag)
            XCTAssertEqual(try list([release(tag), release(dotted)], build: 1622, version: "0.11.1"),
                           dotted, tag)
        }
    }

    func testSemVerOrderingDoesNotOverrideChannelConsent() throws {
        XCTAssertTrue(UpdateVersion.ranksAboveInMixedFeed("v0.12.0-alpha.10", "v0.12.0-alpha.9"))
        XCTAssertTrue(UpdateVersion.ranksAboveInMixedFeed(beta, "v0.12.0-alpha.2184"))
        XCTAssertTrue(UpdateVersion.ranksAboveInMixedFeed("v0.12.0", beta))
        XCTAssertEqual(try list([release(beta), release("v0.12.0-alpha.2184")]), beta)
        XCTAssertNil(try list([release(alpha)], packaged: "BETA"))
        XCTAssertNil(try list([release(alpha)], packaged: "STABLE"))
        XCTAssertNil(try list([release(alpha)], feed: .beta))
        XCTAssertNil(try list([release(beta, prerelease: false)]))
        XCTAssertNil(try list([release(beta, draft: true)]))
    }

    func testSingleBetaEndpointRetainsLegacyOffers() throws {
        XCTAssertTrue(UpdateCheck.Channel.beta.endpoint(repo: "owner/name").hasSuffix("/releases/latest"))
        XCTAssertTrue(UpdateCheck.Channel.dev.endpoint(repo: "owner/name").hasSuffix("/releases?per_page=20"))
        for tag in [alpha, beta] {
            let bytes = try JSONSerialization.data(withJSONObject: release(tag, prerelease: false))
            XCTAssertEqual(UpdateCheck.evaluate(statusCode: 200, data: bytes,
                                                currentVersion: "0.11.1", currentBuild: 1622), .upToDate)
        }
        for tag in ["v0.12.0.BETA.2181", "v0.11.1"] {
            let bytes = try JSONSerialization.data(withJSONObject: release(tag, prerelease: false))
            let result = UpdateCheck.evaluate(statusCode: 200, data: bytes,
                                              currentVersion: "0.9.0", currentBuild: 757)
            guard case .available(let offer) = result else { return XCTFail("Missing legacy update \(tag)") }
            XCTAssertEqual(offer.version, tag)
        }
    }

    func testUnpackedManifestRequiresVersionBuildChannelAndIdentity() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("helm-backport-\(UUID().uuidString)/Helm.app")
        let contents = root.appendingPathComponent("Contents")
        try fm.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root.deletingLastPathComponent()) }
        let info = contents.appendingPathComponent("Info.plist")
        let normal = "com.helm.app"
        func verify(_ version: String, _ build: String?, _ channel: String?, _ tag: String,
                    payloadID: String = "com.helm.app", installedID: String? = "com.helm.app") throws {
            var fields: [String: String] = ["CFBundleIdentifier": payloadID, "CFBundleShortVersionString": version]
            fields["CFBundleVersion"] = build
            fields["HelmChannel"] = channel
            try PropertyListSerialization.data(fromPropertyList: fields, format: .binary, options: 0).write(to: info)
            try Installer.validatePayload(root, expectedVersion: tag, installedID: installedID)
        }
        try verify("0.12.0", "2182", "DEV", alpha)
        try verify("0.12.0", "2183", "BETA", beta)
        try verify("0.12.0", "2181", nil, dotted)
        try verify("0.11.1", "1622", nil, "v0.11.1")
        try verify("0.11.1-dev.17", "1619", nil, "v0.11.1-dev.17")
        XCTAssertThrowsError(try verify("v0.12.0", "2182", "DEV", alpha))
        XCTAssertThrowsError(try verify("0.12.0", "2181", "DEV", alpha))
        XCTAssertThrowsError(try verify("0.12.0", "02182", "DEV", alpha))
        XCTAssertThrowsError(try verify("0.12.0", nil, "DEV", alpha))
        XCTAssertThrowsError(try verify("0.12.0", "2182", nil, alpha))
        XCTAssertThrowsError(try verify("0.12.0", "2182", "BETA", alpha))
        XCTAssertThrowsError(try verify("0.12.0", "2182", "DEV", alpha, payloadID: normal + ".dev")) {
            guard case Installer.InstallError.identityMismatch = $0 else { return XCTFail("Wrong refusal: \($0)") }
        }
        XCTAssertThrowsError(try verify("0.11.1", "1622", nil, "v0.11.1", installedID: nil))
    }
}
