import CryptoKit
import Foundation
import XCTest
@testable import HelmRuntime

final class InstalledReleaseStatusTests: XCTestCase {
    private typealias Reader = InstalledReleaseStatus

    private final class Store: Reader.Journal {
        var serialized: Data?
        var writes = 0
        var dropWrite = false

        func load(for candidate: String) throws -> Reader.Checkpoint? {
            try serialized.map { try JSONDecoder().decode(Reader.Checkpoint.self, from: $0) }
        }

        func replace(for candidate: String, expected: Reader.Checkpoint?, with checkpoint: Reader.Checkpoint) throws {
            XCTAssertEqual(try load(for: candidate), expected)
            writes += 1
            if !dropWrite { serialized = try JSONEncoder().encode(checkpoint) }
        }
    }

    private let key = Curve25519.Signing.PrivateKey()
    private let store = Store()
    private let now = 1_800_259_200
    private var publisher: Data { key.publicKey.rawRepresentation }
    private var archive: String { HexDigest.string(of: SHA256.hash(data: Data("zip".utf8))) }
    private var receipt: Reader.Receipt {
        .init(candidate: String(repeating: "a", count: 64), commit: String(repeating: "b", count: 40),
              buildIdentifier: "002B100", sha256: archive,
              signer: HexDigest.string(of: SHA256.hash(data: publisher)), version: "0.2.1", number: 100,
              appHash: String(repeating: "c", count: 40), helperHash: String(repeating: "d", count: 40))
    }

    private func reader(app: String? = nil, helper: String? = nil, number: Int = 100, pin: Data? = nil) -> Reader {
        Reader(receipt: receipt, journal: store) { [receipt, publisher] in
            .init(version: "0.2.1", number: number, appHash: app ?? receipt.appHash,
                  helperHash: helper ?? receipt.helperHash, publisher: pin ?? publisher)
        }
    }

    private struct Signed {
        let line, digest: String
        func reading(_ time: Int) -> Reader.Reading { .init(digest: digest, readAt: time) }
    }

    private func signed(_ data: Data) throws -> Signed {
        let signature = try key.signature(for: data)
        return Signed(line: "release-status-v1 \(data.base64EncodedString()) \(signature.base64EncodedString())",
                      digest: HexDigest.string(of: SHA256.hash(data: data)))
    }

    private func decision(_ revision: Int, after prior: Signed? = nil, stable: Bool = false,
                          changes: [String: Any] = [:], edit: (String) -> String = { $0 }) throws -> Signed {
        var fields: [String: Any] = [
            "action": "offer", "asset": "Helm-0.2.1.zip", "buildIdentifier": receipt.buildIdentifier,
            "audience": stable ? ["DEV", "BETA", "STABLE"] : ["DEV", "BETA"],
            "candidate": receipt.candidate, "commit": receipt.commit, "expires": now + 86400,
            "family": "com.helm.app", "issued": stable ? now : now - 259200, "number": 100,
            "phase": stable ? "STABLE" : "RC", "platform": "macos",
            "previous": prior?.digest ?? String(repeating: "0", count: 64),
            "repository": "rstrlnkv/Helm", "revision": revision, "schema": 1,
            "sha256": archive, "signer": receipt.signer, "version": "0.2.1",
            "tag": stable ? "v0.2.1" : "v0.2.1-rc.100"
        ]
        fields.merge(changes) { _, rhs in rhs }
        let bytes = try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys, .withoutEscapingSlashes])
        return try signed(Data(edit(try XCTUnwrap(String(data: bytes, encoding: .utf8))).utf8))
    }

    func testStatusOnlyPromotionSurvivesRestartWithNoSubscriptionChange() throws {
        let rc = try decision(1)
        let stable = try decision(2, after: rc, stable: true)
        XCTAssertEqual(try reader().offline().badge, "RC")
        XCTAssertEqual(try reader().reconcile([rc.line], head: rc.reading(now), now: now), .candidate)
        XCTAssertNil(try reader().reconcile([stable.line], head: stable.reading(now), now: now).badge)
        XCTAssertEqual(try reader().offline(), .stable)
        XCTAssertEqual(try reader().reconcile([stable.line], head: stable.reading(now), now: now), .stable)
        XCTAssertEqual(try reader().reconcile([rc.line, stable.line], head: stable.reading(now), now: now), .stable)
        let forged = try decision(1, changes: ["expires": now + 10])
        let switched = try decision(2, after: forged, stable: true)
        XCTAssertThrowsError(try reader().reconcile([forged.line, switched.line], head: switched.reading(now), now: now))
        XCTAssertEqual(store.writes, 2)
        XCTAssertThrowsError(try reader().reconcile([rc.line], head: rc.reading(now), now: now))
        XCTAssertEqual(UpdateCheck.Channel.allCases.map(\.rawValue), ["stable", "beta", "dev"])
        XCTAssertTrue(try UpdateCheck.manifests(Data("[]".utf8), publicKey: publisher).isEmpty)
        XCTAssertThrowsError(try Reader(receipt: receipt, journal: store).offline())
    }

    func testRestorationNeedsTheFullChainAndIndependentRecentHead() throws {
        let rc = try decision(1)
        let stable = try decision(2, after: rc, stable: true)
        let history = [rc.line, stable.line]
        let current = stable.reading(now)
        XCTAssertThrowsError(try reader().reconcile([stable.line], head: current, now: now))
        XCTAssertThrowsError(try reader().reconcile(history, head: rc.reading(now), now: now))
        XCTAssertThrowsError(try reader().reconcile(history, head: stable.reading(now - 1), now: now))
        XCTAssertThrowsError(try reader().reconcile(history, head: stable.reading(now + 1), now: now))
        XCTAssertThrowsError(try reader().reconcile(history, head: current, now: now + 301))
        XCTAssertThrowsError(try reader().reconcile(history, head: stable.reading(now + 86400), now: now + 86400))
        XCTAssertEqual(store.writes, 0)
        store.dropWrite = true
        XCTAssertThrowsError(try reader().reconcile(history, head: current, now: now))
        XCTAssertEqual(try reader().offline(), .candidate)
        store.dropWrite = false
        XCTAssertEqual(try reader().reconcile(history, head: current, now: now + 300), .stable)
        store.serialized = Data("invalid".utf8)
        XCTAssertThrowsError(try reader().offline())
    }

    func testStaleAndConflictingDecisionsNeverAdvanceTheStream() throws {
        let rc = try decision(1)
        _ = try reader().reconcile([rc.line], head: rc.reading(now), now: now)
        for changes in [
            ["revision": 1], ["revision": 3], ["revision": Int.max],
            ["issued": now - 259201], ["issued": now + 1],
            ["expires": now + 90 * 86400 + 1], ["expires": now]
        ] {
            let item = try decision(2, after: rc, stable: true, changes: changes)
            XCTAssertThrowsError(try reader().reconcile([item.line], head: item.reading(now), now: now))
        }
        let wrongParent = try decision(2, stable: true)
        XCTAssertThrowsError(try reader().reconcile([wrongParent.line], head: wrongParent.reading(now), now: now))
        XCTAssertEqual(store.writes, 1)
        let limit = try decision(2, after: rc, stable: true, changes: ["expires": now + 90 * 86400])
        XCTAssertEqual(try reader().reconcile([limit.line], head: limit.reading(now), now: now), .stable)
    }

    func testClosingAnOfferCannotPromoteOrDemoteAndRevocationIsTerminal() throws {
        let rc = try decision(1)
        let closed = try decision(2, after: rc, changes: ["action": "close"])
        let stable = try decision(3, after: closed, stable: true)
        for action in ["close", "revoke"] {
            let end = try decision(4, after: stable, stable: true, changes: ["action": action])
            let reopened = try decision(5, after: end, stable: true)
            store.serialized = nil
            let history = [rc.line, closed.line, stable.line]
            XCTAssertEqual(try reader().reconcile(history + [end.line], head: end.reading(now), now: now), .candidate)
            XCTAssertThrowsError(try reader().reconcile([reopened.line], head: reopened.reading(now), now: now))
            store.serialized = nil
            XCTAssertEqual(try reader().reconcile(history, head: stable.reading(now), now: now), .stable)
            XCTAssertEqual(try reader().reconcile([end.line], head: end.reading(now), now: now), .stable)
            XCTAssertEqual(try reader().offline(), .stable)
        }
        store.serialized = nil
        let revoked = try decision(2, after: rc, changes: ["action": "revoke"])
        let next = try decision(3, after: revoked, stable: true)
        XCTAssertEqual(try reader().reconcile([rc.line, revoked.line], head: revoked.reading(now), now: now), .candidate)
        XCTAssertThrowsError(try reader().reconcile([next.line], head: next.reading(now), now: now))
    }

    func testWrongIdentityAndNoncanonicalSignedBytesAreRefused() throws {
        let rc = try decision(1)
        for bad in [reader(app: receipt.helperHash), reader(helper: receipt.appHash), reader(number: 101),
                    reader(pin: Curve25519.Signing.PrivateKey().publicKey.rawRepresentation)] {
            XCTAssertThrowsError(try bad.reconcile([rc.line], head: rc.reading(now), now: now))
        }
        let changes: [String: Any] = [
            "schema": 2, "repository": "other/Helm", "signer": archive, "candidate": archive,
            "commit": receipt.appHash, "sha256": receipt.candidate, "number": 101, "buildIdentifier": "002B101",
            "family": "com.helm.app.dev", "platform": "macOS", "version": "0.2.2", "asset": "other.zip",
            "audience": ["STABLE"], "tag": "v0.2.1", "extra": 1
        ]
        for (field, value) in changes {
            let other = try decision(1, changes: [field: value])
            XCTAssertThrowsError(try reader().reconcile([other.line], head: other.reading(now), now: now), field)
        }
        for item in [try decision(1) { $0 + " " },
                     try decision(1) { $0.replacingOccurrences(of: "{", with: "{\"schema\":1,") },
                     try decision(1) { $0.replacingOccurrences(of: "\"number\":100", with: "\"number\":100.0") }] {
            XCTAssertThrowsError(try reader().reconcile([item.line], head: item.reading(now), now: now))
        }
        let wrong = try decision(1, changes: ["expires": now + 1])
        let badSignature = rc.line.split(separator: " ").dropLast().joined(separator: " ") + " " + (wrong.line.split(separator: " ").last ?? "")
        for text in [rc.line + "\n", rc.line + " ", rc.line + rc.line, String(repeating: "a", count: 8193), badSignature] {
            XCTAssertThrowsError(try reader().reconcile([text], head: rc.reading(now), now: now))
        }
        XCTAssertEqual(store.writes, 0)
    }
}

extension InstalledReleaseStatusTests {
    func testProtectedHistoryReplaysOnlyObservedPromotions() throws {
        let rc = try decision(1)
        let stable = try decision(2, after: rc, stable: true)
        let revoked = try decision(3, after: stable, stable: true, changes: ["action": "revoke"])
        let installation = Reader.Installation(version: receipt.version, number: receipt.number,
                                               appHash: receipt.appHash, helperHash: receipt.helperHash,
                                               publisher: publisher)
        let path = "/fixture/Helm.app"
        typealias History = InstalledReleaseHistory
        func observation(_ items: [Signed]) -> History.Observation {
            .init(lines: items.map(\.line), head: items.last!.reading(now), checkedAt: now)
        }
        func replay(_ observations: [History.Observation], id: UInt64 = 10) throws -> Reader.Phase {
            let history = History(schema: 1, path: path, volume: "fixture", bundleFileID: 10, receipt: receipt, observations: observations)
            let data = try JSONEncoder().encode(history)
            let restored = try JSONDecoder().decode(History.self, from: data)
            return try restored.phase(at: path, volumeID: "fixture", fileID: id, installation: installation, now: now + 86401)
        }
        let first = observation([rc, stable])
        XCTAssertEqual(try replay([first]), .stable)
        XCTAssertEqual(try replay([first, observation([revoked])]), .stable)
        XCTAssertEqual(try replay([observation([rc, stable, revoked])]), .candidate)
        XCTAssertThrowsError(try replay([first], id: 11))
        XCTAssertThrowsError(try replay([observation([stable])]))
        XCTAssertThrowsError(try replay([first, observation([rc])]))
        XCTAssertThrowsError(try replay([.init(lines: first.lines, head: first.head, checkedAt: now + 301)]))
    }
}
