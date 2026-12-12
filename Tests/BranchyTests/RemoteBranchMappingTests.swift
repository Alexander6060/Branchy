import XCTest

@testable import Branchy

final class RemoteBranchMappingTests: XCTestCase {
    private var folder: URL!
    private var path: String { folder.appendingPathComponent("Local").path }
    private var remote: String { folder.appendingPathComponent("Remote.git").path }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await git("init", "-b", "main")
        try await git("config", "core.hooksPath", "/dev/null")
        try await git("config", "user.name", "Branchy Tests")
        try await git("config", "user.email", "tests@example.invalid")
        try await git("config", "commit.gpgSign", "false")
        try await git("commit", "--allow-empty", "-m", "Base")
        try await git("init", "--bare", "-b", "main", remote)
        try await git("remote", "add", "origin", remote)
        // Identical tips must not allow a lease for one branch to delete another.
        try await git(
            "push", "origin", "main", "HEAD:refs/heads/live", "HEAD:refs/heads/release", "HEAD:refs/heads/team/live")
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    @discardableResult private func git(_ args: String...) async throws -> String {
        try await Git.line(args, at: path)
    }

    private func deletion(branch: String) async throws -> RepoAction {
        let repo = try await Repository.load(path: path, exclusions: [])
        let ref = try XCTUnwrap(repo.remoteBranches.first { $0.name == "origin/\(branch)" })
        var action = RepoAction(.deleteRemoteBranch, repo.trees[0], source: branch)
        action.bind(ref)
        action.reviewedPush = try await .init(remote: "origin", at: path)
        return action
    }

    private func expectRefusal(_ action: RepoAction, file: StaticString = #filePath, line: UInt = #line) async throws {
        let before = try await git("-C", remote, "show-ref")
        do {
            _ = try await action.execute()
            XCTFail("Expected an ambiguous or stale mapping to block \(action.kind)", file: file, line: line)
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("fetch refspecs"), file: file, line: line)
        }
        let after = try await git("-C", remote, "show-ref")
        XCTAssertEqual(before, after, file: file, line: line)
    }

    func testRechecksRemappedBranchAfterReviewEvenWhenBothTipsMatch() async throws {
        let action = try await deletion(branch: "live")
        try await action.verifyRemoteDeletion()
        try await git("config", "remote.origin.fetch", "+refs/heads/release:refs/remotes/origin/live")
        try await expectRefusal(action)
    }

    func testOverlappingRemoteDestinationsCannotRedirectDeletion() async throws {
        let action = try await deletion(branch: "team/live")
        try await git("remote", "add", "review", remote)
        try await git("config", "remote.review.fetch", "+refs/heads/*:refs/remotes/origin/team/*")
        try await expectRefusal(action)
        try await git("config", "remote.review.fetch", "+refs/heads/*:refs/remotes/Origin/team/*")
        try await expectRefusal(action)
    }

    func testDeletedOrExcludedMappingsCannotUseStaleTrackingRef() async throws {
        let action = try await deletion(branch: "team/live")
        try await git("config", "--add", "remote.origin.fetch", "^refs/heads/team/*")
        try await expectRefusal(action)
        try await git("config", "--unset-all", "remote.origin.fetch")
        try await expectRefusal(action)
    }

    func testExactAndWildcardMappingsAllowOnlyTheSelectedDeletion() async throws {
        let action = try await deletion(branch: "team/live")
        try await action.verifyRemoteDeletion()
        try await git("config", "remote.origin.fetch", "refs/heads/team/live:refs/remotes/origin/team/live")
        try await action.verifyRemoteDeletion()
        try await git("config", "remote.origin.fetch", "+refs/heads/team/*:refs/remotes/origin/team/*")
        _ = try await action.execute()
        let names = try await git("-C", remote, "for-each-ref", "--format=%(refname:short)", "refs/heads")
        XCTAssertEqual(Set(names.split(separator: "\n")), ["main", "release", "live"])
    }

    func testMainFetchCannotOverwriteUnrelatedMappingOrSymbolicRef() async throws {
        let action = RepoAction(.fromMain, Checkout(path: path))
        try await git("config", "remote.origin.fetch", "+refs/heads/release:refs/remotes/origin/main")
        try await expectMainRefusal(action)
        try await git("config", "remote.origin.fetch", "+refs/heads/*:refs/remotes/origin/*")
        try await git("symbolic-ref", "refs/remotes/origin/main", "refs/heads/main")
        try await expectMainRefusal(action)
    }

    private func expectMainRefusal(_ action: RepoAction) async throws {
        do {
            _ = try await action.fetchMain()
            XCTFail("Expected a conflicting mapping to block fetch")
        } catch { XCTAssertTrue(error.localizedDescription.contains("fetch refspecs")) }
    }

    func testSingleBranchCloneCanFetchMainWithoutAnExistingMainMapping() async throws {
        try await git("config", "remote.origin.fetch", "+refs/heads/release:refs/remotes/origin/release")
        try await git("update-ref", "-d", "refs/remotes/origin/main")
        let action = RepoAction(.fromMain, Checkout(path: path))
        let tip = try await action.fetchMain()
        let actual = try await git("-C", remote, "rev-parse", "main")
        XCTAssertEqual(tip, actual)
    }
}
