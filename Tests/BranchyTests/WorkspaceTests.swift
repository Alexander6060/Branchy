import XCTest

@testable import Branchy

final class WorkspaceTests: XCTestCase {
    func testScanGroupsWorktreesEvenWhenTheLinkArrivesFirst() throws {
        var progress = Discovery.Progress()
        progress.found = ["/one/linked", "/two/project"]
        progress.commonDirectories = ["/one/linked": "/one/project/.git", "/two/project": "/two/project/.git"]
        let early = DiscoveredProject.group(progress, known: [])
        XCTAssertEqual(early.first?.path, "/one/linked")
        progress.found.append("/one/project")
        progress.commonDirectories["/one/project"] = "/one/project/.git"
        let groups = DiscoveredProject.group(progress, known: ["/two/project/.git"])
        XCTAssertEqual(groups.map(\.id), early.map(\.id))
        XCTAssertEqual(groups.map(\.known), [false, true])
        XCTAssertEqual(groups[0].path, "/one/project")
        XCTAssertTrue(groups[0].matches("linked"))
        XCTAssertTrue(groups[0].matches("project"))
        XCTAssertEqual(groups[0].paths.count, 2)
    }

    func testMenuKeepsFreeAndRemoteBranchesSeparateFromWorktrees() throws {
        let refs = BranchRef.parse(
            "refs/heads/main\torigin/main\t\t1\torigin\trefs/heads/main\n"
                + "refs/heads/feature\t\t\t2\t\t\nrefs/remotes/origin/main\t\t\t3\t\t\n")
        var checkout = Checkout(path: "/work/Orchard")
        checkout.branch = "main"
        let repo = Repository(id: "/work/Orchard/.git", trees: [checkout], refs: refs, remotes: ["origin"])
        let expanded = try XCTUnwrap(ProjectMatch(repo, search: "", branches: true, remote: true))
        XCTAssertEqual(expanded.refs.map(\.name), ["feature", "origin/main"])
        XCTAssertEqual(expanded.trees, [checkout])
        XCTAssertNil(ProjectMatch(repo, search: "feature"))
        XCTAssertEqual(ProjectMatch(repo, search: "FeAture", branches: true)?.trees, [])
        XCTAssertNil(ProjectMatch(repo, search: "origin", branches: true))
        XCTAssertEqual(ProjectMatch(repo, search: "origin", remote: true)?.refs.map(\.name), ["origin/main"])
        XCTAssertEqual(ProjectMatch(repo, search: "orchard")?.trees, [checkout])
    }

    func testBranchActionsPreferTheActiveWorktreeEvenWhenOnlyABranchMatches() throws {
        let primary = Checkout(path: "/work/Orchard", branch: "main")
        let linked = Checkout(path: "/work/Orchard-sidebar", branch: "fix/sidebar")
        let refs = BranchRef.parse("refs/heads/feature/palette\t\t\t3\t\t\n")
        var repo = Repository(id: "/work/Orchard/.git", trees: [primary, linked], refs: refs, remotes: [])
        let match = try XCTUnwrap(ProjectMatch(repo, search: "palette", branches: true))
        XCTAssertTrue(match.trees.isEmpty)
        XCTAssertEqual(match.repo.actionTarget(preferring: linked.path), linked)
        XCTAssertEqual(match.repo.actionTarget(preferring: "/another/repo"), primary)
        repo.trees[1].unavailable = "Missing worktree"
        XCTAssertEqual(repo.actionTarget(preferring: linked.path), primary)
    }

    func testWorkspaceAndShortcutOrder() {
        XCTAssertEqual(WorkspacePage.allCases, [.history, .changes, .branches, .tools])
    }
}
