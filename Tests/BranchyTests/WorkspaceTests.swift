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
        XCTAssertEqual(expanded.worktrees.regular, [checkout])
        XCTAssertNil(ProjectMatch(repo, search: "feature"))
        XCTAssertEqual(ProjectMatch(repo, search: "FeAture", branches: true)?.worktrees.regular, [])
        XCTAssertNil(ProjectMatch(repo, search: "origin", branches: true))
        XCTAssertEqual(ProjectMatch(repo, search: "origin", remote: true)?.refs.map(\.name), ["origin/main"])
        XCTAssertEqual(ProjectMatch(repo, search: "orchard")?.worktrees.regular, [checkout])
    }

    func testDetachedWorktreesCollapseWithoutChangingTheRepositoryOrHidingSearchMatches() throws {
        let main = Checkout(path: "/work/Orchard", branch: "main")
        let detached = Checkout(path: "/work/Review", head: "abcdef1234")
        let linked = Checkout(path: "/work/Topic", branch: "topic")
        let locked = Checkout(path: "/work/Archive", head: "abcdef1234", locked: true)
        let repo = Repository(id: "/work/Orchard/.git", trees: [main, detached, linked, locked], refs: [], remotes: [])
        let match = try XCTUnwrap(ProjectMatch(repo, search: ""))
        XCTAssertEqual(match.worktrees.visible(showDetached: false), [main, linked])
        XCTAssertEqual(match.worktrees.detached, [detached, locked])
        XCTAssertEqual(match.worktrees.visible(showDetached: true), [main, linked, detached, locked])
        XCTAssertEqual(match.repo.actionTarget(preferring: detached.path), detached)
        XCTAssertEqual(ProjectMatch(repo, search: "Orchard")?.worktrees.regular, [main, linked])
        XCTAssertEqual(ProjectMatch(repo, search: "review")?.worktrees.regular, [detached])
        XCTAssertEqual(ProjectMatch(repo, search: "abcDEF")?.worktrees.regular, [detached, locked])
    }

    func testDetachedOnlyRepositoryStillHasADisclosureAndBareRepositoriesStayVisible() throws {
        let tree = Checkout(path: "/work/Orchard", head: "abcdef1234")
        let repo = Repository(id: "/work/Orchard/.git", trees: [tree], refs: [], remotes: [])
        let match = try XCTUnwrap(ProjectMatch(repo, search: ""))
        XCTAssertTrue(match.worktrees.visible(showDetached: false).isEmpty)
        XCTAssertEqual(match.worktrees.detached, [tree])
        let bare = Checkout(path: "/work/bare.git", bare: true)
        XCTAssertEqual(WorktreeGroups([bare]).visible(showDetached: false), [bare])
    }

    func testQuickActionsBranchSearchIgnoresUndisplayedHashSuffixes() throws {
        let main = Checkout(path: "/work/Orchard", head: "123456789db", branch: "main")
        let detached = Checkout(path: "/work/Review", head: "123456789db")
        let refs = BranchRef.parse("refs/heads/db\t\t\t3\t\t\n")
        let repo = Repository(id: "/work/Orchard/.git", trees: [main, detached], refs: refs, remotes: [])
        let match = try XCTUnwrap(ProjectMatch(repo, search: "db", branches: true))
        XCTAssertEqual(match.refs.map(\.name), ["db"])
        XCTAssertTrue(match.worktrees.visible(showDetached: true).isEmpty)
    }

    func testBranchActionsPreferTheActiveWorktreeEvenWhenOnlyABranchMatches() throws {
        let primary = Checkout(path: "/work/Orchard", branch: "main")
        let linked = Checkout(path: "/work/Orchard-sidebar", branch: "fix/sidebar")
        let refs = BranchRef.parse("refs/heads/feature/palette\t\t\t3\t\t\n")
        var repo = Repository(id: "/work/Orchard/.git", trees: [primary, linked], refs: refs, remotes: [])
        let match = try XCTUnwrap(ProjectMatch(repo, search: "palette", branches: true))
        XCTAssertTrue(match.worktrees.regular.isEmpty)
        XCTAssertEqual(match.repo.actionTarget(preferring: linked.path), linked)
        XCTAssertEqual(match.repo.actionTarget(preferring: "/another/repo"), primary)
        repo.trees[1].unavailable = "Missing worktree"
        XCTAssertEqual(repo.actionTarget(preferring: linked.path), primary)
    }

    func testWorkspaceAndShortcutOrder() {
        XCTAssertEqual(WorkspacePage.allCases, [.history, .changes, .branches, .tools])
    }
}
