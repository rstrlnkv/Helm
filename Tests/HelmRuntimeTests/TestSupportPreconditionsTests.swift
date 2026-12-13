import Foundation
import HelmTestSupport
import XCTest

final class TestSupportPreconditionsTests: XCTestCase {
    func testLookingForAnAbsentPackageDoesNotReturnTheFilesystemRoot() throws {
        XCTAssertThrowsError(try RepoSource.root(above: URL(fileURLWithPath: "/")))
        let package = scratchDirectory("test-repository")
        try Data().write(to: package.appendingPathComponent("Package.swift"))
        let nested = package.appendingPathComponent("Tests/Support")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        XCTAssertEqual(try RepoSource.root(above: nested).path, package.path)
    }

    func testAnAbsentSimulatedPromptFailsTheWait() async {
        let expected = XCTExpectedFailure.Options()
        expected.issueMatcher = { $0.compactDescription.contains("the simulated prompt") }
        XCTExpectFailure("The gate was deliberately left empty", options: expected)
        await PromptGate().reached(within: 0)
    }

    func testAnArrivingPromptCanBeReleased() async {
        let gate = PromptGate()
        let response = Task { await gate.arrive() }
        await gate.reached()
        await gate.open()
        await response.value
    }
}
