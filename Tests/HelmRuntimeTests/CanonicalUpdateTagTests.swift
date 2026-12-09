// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Helm

import XCTest
@testable import HelmRuntime

final class CanonicalUpdateTagTests: XCTestCase {
    private let bridge = "v0.12.0.DEV.2180"
    private let alpha = "v0.12.0-alpha.2181"

    private func release(_ tag: String, prerelease: Bool? = true, draft: Bool? = false) -> String {
        ReleaseJSON.release(tag: tag, prerelease: prerelease, draft: draft,
                            assets: [(name: "Helm-0.12.0.zip", url: "https://example.com/Helm-0.12.0.zip")])
    }

    private func feed(_ releases: [String], version: String = "0.12.0", build: Int? = 2180,
                      channel: UpdateCheck.Channel = .dev, packaged: String? = "DEV") -> UpdateCheck.Outcome {
        UpdateCheck.evaluateList(statusCode: 200, data: ReleaseJSON.list(releases),
                                 currentVersion: version, currentBuild: build, channel: channel,
                                 packagedChannel: packaged)
    }

    func testTheDottedBridgeOffersTheHigherCanonicalBuildWithoutOfferingItself() {
        let fixtures = [release(bridge), release(alpha)]
        for list in [fixtures, Array(fixtures.reversed())] {
            guard case .available(let candidate) = feed(list) else { return XCTFail("No alpha offer") }
            XCTAssertEqual(candidate.version, alpha)
            XCTAssertNotNil(candidate.zipURL)
        }
        XCTAssertEqual(feed(fixtures, build: 2181), .upToDate)
        XCTAssertEqual(feed([release(bridge)]), .upToDate)
    }

    func testMalformedCanonicalFamilyCannotHideTheBridge() {
        let bad = [
            "v00.13.0-alpha.2181", "v0.013.0-alpha.2181", "v0.13.00-alpha.2181",
            "v0.13.0-alpha.02181", "v0.13.0-alpha.١", "v０.13.0-alpha.2181",
            "v0.13.0-alpha.2181+build", "v0.13.0-alpha.2181.2", "v0.13.0-alpha",
            "V0.13.0-alpha.2181", "0.13.0-alpha.2181", "v0.13.0-ALPHA.2181",
            "v0.13.0-alpha.999999999999999999999999", "v0.13.0-beta.01",
        ]
        for tag in bad {
            XCTAssertNil(UpdateVersion.canonicalPrerelease(tag), tag)
            guard case .available(let candidate) = feed([release(tag), release(bridge)],
                                                          version: "0.11.2", build: 2023)
            else { return XCTFail("Missing bridge with \(tag)") }
            XCTAssertEqual(candidate.version, bridge, tag)
        }
    }

    func testSemanticOrderWithinOneCore() {
        let tags = ["v0.12.0-alpha.9", "v0.12.0.DEV.10", "v0.12.0-alpha.11",
                    "v0.12.0.BETA.2", "v0.12.0-beta.3", "v0.12.0"]
        for (index, tag) in tags.enumerated() {
            for other in tags[..<index] {
                XCTAssertTrue(UpdateVersion.ranksAboveInMixedFeed(tag, other))
                XCTAssertFalse(UpdateVersion.ranksAboveInMixedFeed(other, tag))
            }
        }
        let stable = ReleaseJSON.release(tag: "v0.12.0", prerelease: false)
        guard case .available(let candidate) = feed([release(alpha), stable]) else {
            return XCTFail("Same-core stable without a build hid the numbered update")
        }
        XCTAssertEqual(candidate.version, alpha)
    }

    func testCanonicalOffersRequireAHigherBuildAndNoChannelOrCoreDowngrade() {
        for tag in [alpha, "v0.13.0-alpha.2181"] {
            XCTAssertEqual(feed([release(tag)], build: 2181), .upToDate)
            XCTAssertEqual(feed([release(tag)], build: 2182), .upToDate)
            XCTAssertEqual(feed([release(tag)], build: nil), .upToDate)
        }
        XCTAssertEqual(feed([release(alpha)], packaged: "BETA"), .upToDate)
        XCTAssertEqual(feed([release(alpha)], packaged: "STABLE"), .upToDate)
        XCTAssertEqual(feed([release(alpha)], packaged: nil), .upToDate)
        XCTAssertEqual(feed([release(alpha)], version: "0.13.0"), .upToDate)
        let beta = "v0.12.0-beta.2182"
        let laterAlpha = "v0.12.0-alpha.2183"
        guard case .available(let preferred) = feed([release(laterAlpha), release(beta)]) else {
            return XCTFail("No beta offer in the opted-in DEV list")
        }
        XCTAssertEqual(preferred.version, beta)
        guard case .available(let fallback) = feed([release(beta), release(laterAlpha)], build: 2182) else {
            return XCTFail("An already installed build number hid the eligible DEV offer")
        }
        XCTAssertEqual(fallback.version, laterAlpha)
    }

    func testThePublishedFlagsAndTheSingleBetaEndpointStillGateOffers() {
        XCTAssertEqual(UpdateCheck.Channel.beta.endpoint(repo: "rstrlnkv/Helm"),
                       "https://api.github.com/repos/rstrlnkv/Helm/releases/latest")
        XCTAssertEqual(UpdateCheck.Channel.dev.endpoint(repo: "rstrlnkv/Helm"),
                       "https://api.github.com/repos/rstrlnkv/Helm/releases?per_page=20")
        XCTAssertEqual(feed([release(alpha, prerelease: false)]), .upToDate)
        XCTAssertEqual(feed([release(alpha, prerelease: nil)]), .upToDate)
        XCTAssertEqual(feed([release(alpha, draft: true)]), .upToDate)
        XCTAssertEqual(feed([release(alpha)], channel: .beta), .upToDate)
        for tag in [alpha, "v0.12.0-beta.2182"] {
            let latest = ReleaseJSON.releaseData(tag: tag, prerelease: false)
            XCTAssertEqual(UpdateCheck.evaluate(statusCode: 200, data: latest, currentVersion: "0.11.1",
                                                currentBuild: 1622), .upToDate)
        }
        let legacy = ReleaseJSON.releaseData(tag: "v0.12.0.BETA.2180", prerelease: false)
        guard case .available(let candidate) = UpdateCheck.evaluate(statusCode: 200, data: legacy,
                                                                     currentVersion: "0.11.1", currentBuild: 1622)
        else { return XCTFail("The historical Beta feed lost its offer") }
        XCTAssertEqual(candidate.version, "v0.12.0.BETA.2180")
    }
}
