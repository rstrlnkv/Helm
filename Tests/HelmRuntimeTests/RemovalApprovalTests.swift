import Foundation
import XCTest
import HelmTestSupport
@testable import HelmRuntime

final class RemovalApprovalTests: XCTestCase {
    func testAnApprovalDoesNotSurviveAFileSwapOrLateCreation() throws {
        let root = scratchDirectory("approved-item")
        let file = root.appendingPathComponent("selected")
        let absent = root.appendingPathComponent("absent")
        let fm = FileManager.default
        let initial = UserFileScope.approve([file.path, absent.path])
        try Data([1]).write(to: file)
        let approved = UserFileScope.approve([file.path])
        XCTAssertEqual(approved.allowed.count, 1)
        try fm.moveItem(at: file, to: root.appendingPathComponent("backup"))
        try Data([2]).write(to: file)
        for gate in [initial, approved] {
            let result = HelmTrash.remove(approved: gate.allowed, outOfScope: gate.refused, module: "test",
                                          trashing: { _ in XCTFail("unapproved item reached the move") })
            XCTAssertEqual(result.removed, [])
            XCTAssertEqual(result.freedBytes, 0)
            XCTAssertEqual(result.refused.first { $0.path == file.path }?.reason, .changedSinceScan)
            if gate.allowed.count == 2 {
                XCTAssertEqual(result.refused.first { $0.path == absent.path }?.reason, .missing)
            }
        }
        XCTAssertEqual(try Data(contentsOf: file), Data([2]))
    }

    func testTheMoveUsesTheCheckedDirectoryAndReportsEachRequestedName() throws {
        let root = scratchDirectory("approved-alias")
        let fm = FileManager.default
        let directory = root.appendingPathComponent("actual")
        let link = root.appendingPathComponent("alias")
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: link, withDestinationURL: directory)
        let file = directory.appendingPathComponent("item")
        try Data([1]).write(to: file)
        let asked = link.appendingPathComponent("item").path
        let gate = UserFileScope.approve([asked, file.path, asked])
        XCTAssertEqual(gate.allowed.count, 3)
        let expected = file.resolvingSymlinksInPath().path
        let bin = root.appendingPathComponent("simulated-trash")
        var moved: [String] = []
        let result = HelmTrash.remove(approved: gate.allowed, module: "test", trashing: { url in
            moved.append(url.path)
            try fm.moveItem(at: url, to: bin)
        })
        XCTAssertEqual(moved, [expected])
        XCTAssertEqual(try Data(contentsOf: bin), Data([1]))
        XCTAssertEqual(result.removed.count, 2)
        XCTAssertEqual(Set(result.removed), [asked, file.path])
        XCTAssertTrue(result.refused.isEmpty)
    }

    func testARepointedParentCannotRedirectAnApprovedMove() throws {
        let root = scratchDirectory("approved-redirect")
        let fm = FileManager.default
        let original = root.appendingPathComponent("first")
        let other = root.appendingPathComponent("second")
        let alias = root.appendingPathComponent("alias")
        for folder in [original, other] {
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            try Data([1]).write(to: folder.appendingPathComponent("file"))
        }
        try fm.createSymbolicLink(at: alias, withDestinationURL: original)
        let gate = UserFileScope.approve([alias.appendingPathComponent("file").path])
        XCTAssertEqual(gate.allowed.count, 1)
        try fm.moveItem(at: alias, to: root.appendingPathComponent("old-link"))
        try fm.createSymbolicLink(at: alias, withDestinationURL: other)
        let result = HelmTrash.remove(approved: gate.allowed, module: "test",
                                      trashing: { _ in XCTFail("the link changed after approval") })
        XCTAssertEqual(result.refused.map(\.reason), [.changedSinceScan])
        XCTAssertTrue(result.removed.isEmpty)
    }

    func testAnAlternativeSpellingCannotExpandTheRemovalScope() {
        for root in ["/private/var", "/private/tmp", "/PRIVATE/USR", "/private/Volumes/Root"] {
            XCTAssertFalse(UserFileScope.isRemovable(root), root)
        }
        let paths = ["working/Unconfirmed.app", "/Applications/uTiLiTiEs",
                     "/Applications/UTILITIES/Example.app", "/sYSTem/Example.app",
                     "/.vol/0/0/Example.app", "/./.NoFollow/path/Example.app",
                     "/first/../.resolve/path/Example.app", "/tmp/bad\0name.app"]
        XCTAssertEqual(RemovableScope.partition(paths).refused, paths)
        let shared = paths.filter { !$0.hasPrefix("/Applications/") }
        XCTAssertEqual(UserFileScope.partition(shared).refused, shared)
        XCTAssertEqual(RemovableScope.partition(["/Applications/UtilitiesExtra.app"]).allowed.count, 1)
        XCTAssertTrue(UserFileScope.isRemovable("/tmp/normal/.vol/text"))
    }

    func testAFileReferenceHasNoMovablePathAndTheLegacyResolverReturns() {
        let value = "/.file/id=0.0"
        XCTAssertFalse(RemovableScope.isRemovable(value))
        XCTAssertFalse(UserFileScope.isRemovable(value))
        XCTAssertEqual(PathCanonical.resolvingAncestors(value), value)
    }

    func testParentTraversalThroughALinkCannotChooseAnotherObject() throws {
        let root = scratchDirectory("scope-through-link")
        let fm = FileManager.default
        let caches = root.appendingPathComponent("Library/Caches")
        let outside = root.appendingPathComponent("Documents")
        let nested = outside.appendingPathComponent("Folder")
        try fm.createDirectory(at: nested, withIntermediateDirectories: true)
        try fm.createDirectory(at: caches, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: caches.appendingPathComponent("link"), withDestinationURL: nested)
        let file = outside.appendingPathComponent("notes")
        try Data([1]).write(to: file)
        let asked = caches.path + "/link/../notes"
        XCTAssertEqual(PathCanonical.identity(of: asked), PathCanonical.identity(of: file.path))
        XCTAssertNotNil(PathCanonical.identity(of: asked))
        XCTAssertFalse(RemovableScope.isRemovable(asked, home: root.path))
        XCTAssertTrue(RemovableScope.isRemovable(caches.path + "/link", home: root.path))
    }

    func testAReplacementInTheSameDirectoryIsNotTheApprovedFile() throws {
        let root = scratchDirectory("replacement-during-removal")
        let item = root.appendingPathComponent("item")
        let first = root.appendingPathComponent("first")
        try Data([1]).write(to: item)
        var readings = 0
        var moves: [URL] = []
        let result = HelmTrash.remove(allowed: [item.path], module: "test", ancestry: { path in
            readings += 1
            if readings == 2 {
                do {
                    try FileManager.default.moveItem(at: item, to: first)
                    try Data([2]).write(to: item)
                } catch { XCTFail("Could not set up the replacement: \(error)") }
            }
            return PathCanonical.ancestryIdentity(of: path)
        }, trashing: { moves.append($0) })
        XCTAssertEqual(readings, 2)
        XCTAssertEqual(try Data(contentsOf: first), Data([1]))
        XCTAssertEqual(try Data(contentsOf: item), Data([2]))
        XCTAssertEqual(result.refused.map(\.reason), [.changedSinceScan])
        XCTAssertEqual(result.freedBytes, 0)
        XCTAssertTrue(moves.isEmpty)
    }

    func testRelativeAndEmptyPathsNeverReachEitherMovePort() {
        for asked in ["", "relative/report.txt", "relative/app.app", "/tmp/a\0b", "/.file/id=0.0", "/"] {
            let batch = HelmTrash.remove(allowed: [asked], module: "test",
                                         trashing: { _ in XCTFail("unsafe batch move") })
            XCTAssertEqual(batch.refused.map(\.reason), [.outOfScope])
            let single = HelmTrash.removeOne(asked, approved: nil, ancestry: { _ in nil },
                                             trashing: { _ in XCTFail("unsafe move"); return nil })
            guard case .refused(let failure, _) = single else { return XCTFail("unsafe single move") }
            XCTAssertEqual(failure.reason, .outOfScope)
        }
    }
}
