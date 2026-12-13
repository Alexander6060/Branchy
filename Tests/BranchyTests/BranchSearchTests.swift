import XCTest

@testable import Branchy

final class BranchSearchTests: XCTestCase {
    private func local(_ name: String, tracking: String? = nil) -> BranchRef {
        BranchRef(
            name: name, upstream: tracking.map { "origin/" + $0 } ?? "", remote: false, oid: "abc",
            upstreamRemote: tracking == nil ? "" : "origin", upstreamRef: tracking.map { "refs/heads/" + $0 } ?? "")
    }
    private func remote(_ name: String) -> BranchRef {
        BranchRef(name: name, upstream: "", remote: true, oid: "def", upstreamRemote: "", upstreamRef: "")
    }

    func testFuzzyMatchesUseOrderedCharactersWithLocalsFirst() async {
        let refs = [
            remote("origin/ftc"), local("feature/tidy-cache"), local("ftc"), local("tc/f"), remote("origin/main"),
        ]
        let search = await BranchSearch(refs)
        XCTAssertEqual(
            search.matches(query: "F t C").map(\.name),
            ["ftc", "feature/tidy-cache", "origin/ftc"])
        XCTAssertEqual(search.matches(query: "").map(\.remote), [false, false, false, true, true])
        XCTAssertEqual(search.matches(query: "origmn").map(\.name), ["origin/main"])
        XCTAssertTrue(search.matches(query: "zzz").isEmpty)
    }

    func testRankingKeepsNaturalTiesAndUnicodeMatchesAcrossQueries() async {
        let search = await BranchSearch([
            local("fix-10"), local("fix-02"), local("f-i-x/fix"), local("f-i-x"),
            local("café/修正"), remote("fix"),
        ])
        XCTAssertEqual(search.matches(query: "FIX").map(\.name), ["fix-02", "fix-10", "f-i-x/fix", "f-i-x", "fix"])
        XCTAssertEqual(search.matches(query: "CAFE\u{301} 修").map(\.name), ["café/修正"])
        XCTAssertEqual(search.matches(query: "C正").map(\.name), ["café/修正"])
        XCTAssertEqual(search.matches(query: "   "), search.matches(query: ""))
    }

    func testAmbiguousTrackingStillRequiresAnExplicitLocalName() {
        let tree = Checkout(path: "/repo")
        let ref = remote("origin/tip")
        let refs = [ref, local("a", tracking: "tip"), local("b", tracking: "tip")]
        let repo = Repository(id: "/repo/.git", trees: [tree], refs: refs, remotes: ["origin"])
        XCTAssertNil(repo.checkoutTarget(for: ref).action(in: tree))
        let named = Repository(
            id: repo.id, trees: [tree], refs: refs + [local("tip", tracking: "tip")], remotes: repo.remotes)
        XCTAssertEqual(named.checkoutTarget(for: ref).action(in: tree)?.source, "tip")
    }

    func testRemoteSwitchUsesActualTrackingBranchAndNeverReassignsAnOccupiedTree() throws {
        let ref = remote("origin/main")
        let trunk = local("trunk", tracking: "main")
        let tree = Checkout(path: "/repo", branch: "topic")
        var repo = Repository(id: "/repo/.git", trees: [tree], refs: [ref, local("main"), trunk], remotes: ["origin"])
        let action = try XCTUnwrap(repo.checkoutTarget(for: ref).action(in: tree))
        XCTAssertEqual(action.source, "trunk")
        XCTAssertEqual(action.expectedRef, trunk.id)
        XCTAssertFalse(action.option)
        repo.trees.append(Checkout(path: "/linked", branch: "trunk"))
        XCTAssertNil(repo.checkoutTarget(for: ref).action(in: tree))
        XCTAssertNil(repo.checkoutTarget(for: trunk).action(in: tree))
    }

    func testNameConflictNeedsExplicitLocalName() throws {
        let ref = remote("team/shared/changes")
        let tree = Checkout(path: "/repo")
        let repo = Repository(id: "/repo/.git", trees: [tree], refs: [ref, local("changes")], remotes: ["team/shared"])
        let target = repo.checkoutTarget(for: ref)
        XCTAssertNil(target.action(in: tree))
        let action = try XCTUnwrap(target.action(in: tree, named: "review"))
        XCTAssertTrue(action.option)
        XCTAssertEqual(action.name, "review")
        XCTAssertEqual(action.source, ref.id)
        XCTAssertEqual(action.expectedObject, ref.oid)
        XCTAssertNil(repo.checkoutTarget(for: remote("orphan/main")).action(in: tree))
    }
}
