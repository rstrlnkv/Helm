import CryptoKit
import XCTest
import HelmTestSupport
@testable import HelmRuntime

final class InstalledReleaseHistoryTests: XCTestCase {
    func testUserWritableHistoryIsNeverAuthoritative() throws {
        let file = scratchDirectory("untrusted-history").appendingPathComponent("history.json")
        try Data("{}".utf8).write(to: file)
        XCTAssertNil(InstalledReleaseHistory.protectedData(at: file.path))
        XCTAssertFalse(AppBuild.confirmedStable())
    }

    func testUnsignedObservationCannotConfirmAnOtherwiseMatchingInstallation() {
        let pin = Data(repeating: 0, count: 32)
        let hash = String(repeating: "a", count: 40)
        let digest = String(repeating: "b", count: 64)
        let receipt = InstalledReleaseStatus.Receipt(candidate: digest, commit: hash, buildIdentifier: "002B100",
            sha256: digest, signer: HexDigest.string(of: SHA256.hash(data: pin)), version: "0.2.1", number: 100,
            appHash: hash, helperHash: hash)
        let history = InstalledReleaseHistory(schema: 1, path: "/fixture", volume: "fixture", bundleFileID: 1, receipt: receipt,
            observations: [.init(lines: ["release-status-v1 e30= AA=="], head: .init(digest: digest, readAt: 100), checkedAt: 100)])
        let app = InstalledReleaseStatus.Installation(version: "0.2.1", number: 100, appHash: hash, helperHash: hash, publisher: pin)
        XCTAssertThrowsError(try history.phase(at: "/fixture", volumeID: "fixture", fileID: 1, installation: app, now: 100)) {
            XCTAssertEqual($0 as? InstalledReleaseStatus.Refusal, .envelope)
        }
    }
}

extension InstalledReleaseHistoryTests {
    func testIndependentHeadMustBeFreshAndInstallationStreamsAreSeparate() throws {
        typealias History = InstalledReleaseHistory
        let hash = String(repeating: "a", count: 40)
        let binding = History.Binding(path: "/fixture/Helm.app", volume: "volume", bundleFileID: 1,
            version: "0.12.1", sha256: String(repeating: "b", count: 64), appHash: hash, helperHash: hash, number: 1234)
        let data = try JSONEncoder().encode(binding)
        let path = try History.file(for: data)
        XCTAssertNotEqual(path, History.file(volume: "volume", fileID: 2, hash: hash))
        XCTAssertNotEqual(path, History.file(volume: "other", fileID: 1, hash: hash))
        XCTAssertNotEqual(path, History.file(volume: "volume", fileID: 1, hash: hash + "0"))
        let witness = History.Witness(purpose: "com.helm.app.status-head.v1", candidate: binding.sha256,
                                      statusDigest: binding.sha256, sha256: binding.sha256, readAt: 100)
        XCTAssertThrowsError(try witness.reading(now: 99))
        XCTAssertEqual(try witness.reading(now: 400).readAt, 100)
        XCTAssertThrowsError(try witness.reading(now: 401))
        let head = try JSONEncoder().encode(witness)
        XCTAssertThrowsError(try History.advance(previous: nil, binding: data, witness: head,
                                                 signature: Data(), anchor: Data(), decisions: Data(), now: 100)) {
            XCTAssertEqual($0 as? InstalledReleaseStatus.Refusal, .envelope)
        }
    }
}
