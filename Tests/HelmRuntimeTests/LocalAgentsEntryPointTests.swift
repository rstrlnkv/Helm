import Foundation
import HelmTestSupport
import XCTest

final class LocalAgentsEntryPointTests: XCTestCase {
    private let projectRules = "# Fixture project rules\n\nCheck the fixture input.\n"
    private let sharedRules = "# Shared fixture rules\n\nUse a scratch directory.\n"

    func testManagedEntrySelectsTheCanonicalProjectProfile() throws {
        let root = scratchDirectory("agents-profile")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Fixture Core")
        let target = core.appendingPathComponent("projects/helm/AGENTS.md")
        try put(projectRules, at: target)
        try put(sharedRules, at: core.appendingPathComponent("helm/AGENTS.md"))
        try putAbsoluteEntry(in: checkout, core: core, target: target)

        XCTAssertEqual(try RepoSource.rules(from: checkout, coreDirectory: core), projectRules)
    }

    func testOldLayoutStillWorksWhenTheTrustedRootIsNamedProjects() throws {
        let root = scratchDirectory("agents-named-projects")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("projects")
        try put(projectRules, at: core.appendingPathComponent("helm/AGENTS.md"))
        try putAbsoluteEntry(in: checkout, core: core)

        XCTAssertEqual(try RepoSource.rules(from: checkout, coreDirectory: core), projectRules)
    }

    func testCanonicalRowCannotSelectAnotherRootOrProject() throws {
        let root = scratchDirectory("agents-profile-boundaries")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        try put(projectRules, at: core.appendingPathComponent("projects/helm/AGENTS.md"))
        for path in ["Foreign/projects/helm/AGENTS.md", "Core/projects/other/AGENTS.md",
                     "Core/projects/helm/CLAUDE.md", "Core/nested/projects/helm/AGENTS.md"] {
            let outside = root.appendingPathComponent(path)
            try put(sharedRules, at: outside)
            try putAbsoluteEntry(in: checkout, core: core, target: outside)
            XCTAssertThrowsError(try RepoSource.rules(from: checkout), path)
        }
    }

    func testMissingCanonicalProfileCannotFallBackToOldRules() throws {
        let root = scratchDirectory("agents-profile-missing")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        try put(projectRules, at: core.appendingPathComponent("helm/AGENTS.md"))
        try putAbsoluteEntry(in: checkout, core: core, target: core.appendingPathComponent("projects/helm/AGENTS.md"))

        XCTAssertThrowsError(try RepoSource.rules(from: checkout))
    }

    func testCanonicalProfileCannotLeaveItsProjectViaSymlink() throws {
        let root = scratchDirectory("agents-profile-link")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        let target = core.appendingPathComponent("projects/helm/AGENTS.md")
        let outside = core.appendingPathComponent("other/helm/AGENTS.md")
        try put(sharedRules, at: outside)
        try FileManager.default.createSymbolicLink(at: core.appendingPathComponent("projects"),
                                                    withDestinationURL: outside.deletingLastPathComponent().deletingLastPathComponent())
        try putAbsoluteEntry(in: checkout, core: core, target: target)

        XCTAssertThrowsError(try RepoSource.rules(from: checkout))
    }

    func testRelativeBacktickedEntryReturnsProjectRules() throws {
        let root = scratchDirectory("relative-agents")
        let checkout = root.appendingPathComponent("Helm")
        try put(sharedRules, at: root.appendingPathComponent("Core/AGENTS.md"))
        try put(projectRules, at: root.appendingPathComponent("Core/helm/AGENTS.md"))
        try putRelativeEntry(in: checkout)

        XCTAssertEqual(try RepoSource.rules(from: checkout), projectRules)
    }

    func testScaffoldedAbsoluteEntryReturnsProjectRulesFromConfiguredCore() throws {
        let root = scratchDirectory("absolute-agents")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Fixture Core")
        let configured = root.appendingPathComponent("Core Alias")
        try put(sharedRules, at: core.appendingPathComponent("AGENTS.md"))
        try put(projectRules, at: core.appendingPathComponent("helm/AGENTS.md"))
        try FileManager.default.createSymbolicLink(at: configured, withDestinationURL: core)
        try putAbsoluteEntry(in: checkout, core: core.resolvingSymlinksInPath())

        XCTAssertEqual(try RepoSource.rules(from: checkout, coreDirectory: configured), projectRules)
    }

    func testThreePathEntryReadsProjectRulesFromSiblingCore() throws {
        let root = scratchDirectory("three-path-sibling")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        try putCurrentRules(in: core)
        try putCurrentEntry(in: checkout, core: core)

        XCTAssertEqual(try RepoSource.rules(from: checkout), projectRules)
    }

    func testThreePathEntryAcceptsCanonicalSpellingOfConfiguredCore() throws {
        let root = scratchDirectory("three-path-configured")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Fixture Core")
        let alias = root.appendingPathComponent("Core Alias")
        try putCurrentRules(in: core)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: core)
        try putCurrentEntry(in: checkout, core: core.resolvingSymlinksInPath())

        XCTAssertEqual(try RepoSource.rules(from: checkout, coreDirectory: alias), projectRules)
    }

    func testThreePathEntryRefusesEachRowOutsideCore() throws {
        let root = scratchDirectory("three-path-outside")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        let outside = root.appendingPathComponent("Other Core")
        try putCurrentRules(in: core)
        try putCurrentRules(in: outside)
        let names = ["AGENTS.md", "session-rules.md", "helm/AGENTS.md"]
        for (index, name) in names.enumerated() {
            var paths = names.map { core.appendingPathComponent($0) }
            paths[index] = outside.appendingPathComponent(name)
            try putCurrentEntry(in: checkout, core: core, paths: paths)
            XCTAssertThrowsError(try RepoSource.rules(from: checkout), name)
        }
    }

    func testThreePathEntryRefusesProjectSymlinkOutsideCore() throws {
        let root = scratchDirectory("three-path-symlink")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        let outside = root.appendingPathComponent("Outside/AGENTS.md")
        try put(sharedRules, at: core.appendingPathComponent("AGENTS.md"))
        try put(sharedRules, at: core.appendingPathComponent("session-rules.md"))
        try put(projectRules, at: outside)
        let project = core.appendingPathComponent("helm")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("AGENTS.md"),
                                                    withDestinationURL: outside)
        try putCurrentEntry(in: checkout, core: core)

        XCTAssertThrowsError(try RepoSource.rules(from: checkout))
    }

    func testRelativeEntryWithMissingProjectTargetThrows() throws {
        let root = scratchDirectory("missing-relative-agents")
        let checkout = root.appendingPathComponent("Helm")
        try put(sharedRules, at: root.appendingPathComponent("Core/AGENTS.md"))
        try putRelativeEntry(in: checkout)

        XCTAssertThrowsError(try RepoSource.rules(from: checkout))
    }

    func testAbsoluteEntryWithMissingProjectTargetThrows() throws {
        let root = scratchDirectory("missing-absolute-agents")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        try put(sharedRules, at: core.appendingPathComponent("AGENTS.md"))
        try putAbsoluteEntry(in: checkout, core: core)

        XCTAssertThrowsError(try RepoSource.rules(from: checkout))
    }

    func testDirectRulesDocumentReturnsItsContents() throws {
        let checkout = scratchDirectory("direct-agents")
        try put(projectRules, at: checkout.appendingPathComponent("AGENTS.md"))

        XCTAssertEqual(try RepoSource.rules(from: checkout), projectRules)
    }

    func testSymlinkReturnsRulesFromItsTarget() throws {
        let root = scratchDirectory("symlinked-agents")
        let checkout = root.appendingPathComponent("Helm")
        let target = root.appendingPathComponent("Outside/AGENTS.md")
        try put(projectRules, at: target)
        try FileManager.default.createDirectory(at: checkout, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: checkout.appendingPathComponent("AGENTS.md"),
                                                    withDestinationURL: target)

        XCTAssertEqual(try RepoSource.rules(from: checkout), projectRules)
    }

    func testCloneWithoutLocalEntryReturnsNil() throws {
        let root = scratchDirectory("clone-without-agents")
        let checkout = root.appendingPathComponent("Helm")
        try put("ref: refs/heads/main\n", at: checkout.appendingPathComponent(".git/HEAD"))
        try put(projectRules, at: root.appendingPathComponent("Core/helm/AGENTS.md"))

        XCTAssertNil(try RepoSource.rules(from: checkout))
    }

    func testLinkedWorktreeResolvesRelativeEntryFromMainCheckout() throws {
        let root = scratchDirectory("worktree-agents")
        let checkout = root.appendingPathComponent("Helm")
        let worktree = root.appendingPathComponent("worktrees/topic")
        let gitdir = checkout.appendingPathComponent(".git/worktrees/topic")
        try put("gitdir: \(gitdir.path)\n", at: worktree.appendingPathComponent(".git"))
        try put("../..\n", at: gitdir.appendingPathComponent("commondir"))
        try put(sharedRules, at: root.appendingPathComponent("Core/AGENTS.md"))
        try put(projectRules, at: root.appendingPathComponent("Core/helm/AGENTS.md"))
        try putRelativeEntry(in: checkout)

        XCTAssertEqual(try RepoSource.rules(from: worktree), projectRules)
    }

    func testManagedEntryReadsLegacyRulesFromSiblingCore() throws {
        let root = scratchDirectory("legacy-agents")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        let target = core.appendingPathComponent("helm/CLAUDE.md")
        try put(projectRules, at: target)
        try putAbsoluteEntry(in: checkout, core: core, target: target)

        XCTAssertEqual(try RepoSource.rules(from: checkout), projectRules)
    }

    func testManagedEntryRefusesRulesOutsideSiblingCore() throws {
        let root = scratchDirectory("outside-core-agents")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        let outside = root.appendingPathComponent("Other Core/helm/AGENTS.md")
        try put(projectRules, at: core.appendingPathComponent("helm/AGENTS.md"))
        try put(sharedRules, at: outside)
        try putAbsoluteEntry(in: checkout, core: core, target: outside)

        XCTAssertThrowsError(try RepoSource.rules(from: checkout))
    }

    func testRelativeEntryRefusesAnotherProjectInCore() throws {
        let root = scratchDirectory("other-project-agents")
        let checkout = root.appendingPathComponent("Helm")
        try put(projectRules, at: root.appendingPathComponent("Core/helm/AGENTS.md"))
        try put(sharedRules, at: root.appendingPathComponent("Core/other/AGENTS.md"))
        try putRelativeEntry(in: checkout, project: "other")

        XCTAssertThrowsError(try RepoSource.rules(from: checkout))
    }

    func testManagedEntryRefusesProjectDirectorySymlinkOutsideHelm() throws {
        let root = scratchDirectory("project-link-agents")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        let otherProject = core.appendingPathComponent("other")
        try put(sharedRules, at: otherProject.appendingPathComponent("AGENTS.md"))
        try FileManager.default.createSymbolicLink(at: core.appendingPathComponent("helm"),
                                                    withDestinationURL: otherProject)
        try putAbsoluteEntry(in: checkout, core: core)

        XCTAssertThrowsError(try RepoSource.rules(from: checkout))
    }

    func testManagedEntryRefusesRulesFileSymlinkOutsideHelm() throws {
        let root = scratchDirectory("file-link-agents")
        let checkout = root.appendingPathComponent("Helm")
        let core = root.appendingPathComponent("Core")
        let project = core.appendingPathComponent("helm")
        let outside = root.appendingPathComponent("Outside/AGENTS.md")
        try put(sharedRules, at: outside)
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: project.appendingPathComponent("AGENTS.md"),
                                                    withDestinationURL: outside)
        try putAbsoluteEntry(in: checkout, core: core)

        XCTAssertThrowsError(try RepoSource.rules(from: checkout))
    }

    private func putCurrentRules(in core: URL) throws {
        try put(sharedRules, at: core.appendingPathComponent("AGENTS.md"))
        try put(sharedRules, at: core.appendingPathComponent("session-rules.md"))
        try put(projectRules, at: core.appendingPathComponent("helm/AGENTS.md"))
    }

    private func putCurrentEntry(in checkout: URL, core: URL, paths: [URL]? = nil) throws {
        let paths = paths ?? ["AGENTS.md", "session-rules.md", "helm/AGENTS.md"].map {
            core.appendingPathComponent($0)
        }
        let rows = paths.map { "- `\($0.path)`" }.joined(separator: "\n")
        try put("# Local agent entry point\n\n" + rows + "\n",
                at: checkout.appendingPathComponent("AGENTS.md"))
    }

    private func putRelativeEntry(in checkout: URL, project: String = "helm") throws {
        try put("""
            # Local agent entry point

            Read these fixture files from the checkout:

            - `../Core/AGENTS.md`
            - `../Core/\(project)/AGENTS.md`

            """, at: checkout.appendingPathComponent("AGENTS.md"))
    }

    private func putAbsoluteEntry(in checkout: URL, core: URL, target: URL? = nil) throws {
        let path = target ?? core.appendingPathComponent("helm/AGENTS.md")
        try put("""
            # Local agent entry point

            Read the fixture instructions:

            - Core (if present): \(core.appendingPathComponent("AGENTS.md").path)
            - Project: \(path.path)

            """, at: checkout.appendingPathComponent("AGENTS.md"))
    }

    private func put(_ text: String, at url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
}
