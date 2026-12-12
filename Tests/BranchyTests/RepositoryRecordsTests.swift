import XCTest

@testable import Branchy

final class RepositoryRecordsTests: XCTestCase {
    private var folder: URL!
    private var path: String { folder.path }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await git("init", "-b", "main")
        try await git("config", "core.hooksPath", "/dev/null")
        try await git("config", "user.name", "Branchy Tests")
        try await git("config", "user.email", "tests@example.invalid")
        try await git("config", "commit.gpgSign", "false")
        try await git("commit", "--allow-empty", "-m", "Start a project")
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    @discardableResult private func git(_ args: String...) async throws -> String {
        try await Git.line(args, at: path)
    }

    func testOnlyAvailableCleanLinkedWorktreesAllowRemoval() {
        var clean = Checkout(path: path, branch: "topic")
        XCTAssertNil(clean.worktreeRemovalBlock)
        clean.locked = true
        XCTAssertNotNil(clean.worktreeRemovalBlock)
        XCTAssertNotNil(Checkout(path: path, changes: 1).worktreeRemovalBlock)
        XCTAssertNotNil(Checkout(path: path, bare: true).worktreeRemovalBlock)
        XCTAssertNotNil(Checkout(path: path, operation: "rebase").worktreeRemovalBlock)
        XCTAssertNotNil(Checkout(path: path, unavailable: "Missing").worktreeRemovalBlock)
    }

    func testRemovalRechecksIgnoredFilesEvenWhenWorktreeAppearsClean() async throws {
        let checkout = folder.appendingPathComponent("Linked")
        try await git("worktree", "add", "-b", "topic", checkout.path)
        try ".env\n".write(to: folder.appendingPathComponent(".git/info/exclude"), atomically: true, encoding: .utf8)
        let hidden = checkout.appendingPathComponent(".env")
        try "keep".write(to: hidden, atomically: true, encoding: .utf8)
        let repo = try await Repository.load(path: path, exclusions: [])
        let linked = try XCTUnwrap(repo.trees.first { $0.branch == "topic" })
        XCTAssertEqual(linked.changes, 0)
        XCTAssertNil(linked.worktreeRemovalBlock)
        do {
            _ = try await RepoAction(.remove, linked).execute()
            XCTFail("Worktree with ignored files should be preserved")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("ignored"))
        }
        XCTAssertEqual(try String(contentsOf: hidden, encoding: .utf8), "keep")
    }

    func testPreviewStaysOnSelectedStashAfterRenumbering() async throws {
        let file = folder.appendingPathComponent("draft.md")
        try "first draft".write(to: file, atomically: true, encoding: .utf8)
        try await git("stash", "push", "--include-untracked", "-m", "First draft")
        let stashes = try await RepositorySection.stashes.records(at: path)
        let selected = try XCTUnwrap(stashes.first)
        XCTAssertTrue(selected.matches("FIRST DRAFT"))
        try "second draft".write(to: file, atomically: true, encoding: .utf8)
        try await git("stash", "push", "--include-untracked", "-m", "Second draft")
        let patch = try await selected.stashDiff(at: path)
        XCTAssertTrue(patch.contains("+first draft"))
        XCTAssertFalse(patch.contains("second draft"))
    }

    func testFilterByTagNameSubjectAndCommitPrefix() async throws {
        try await git("tag", "--no-sign", "v1.0")
        let tags = try await RepositorySection.tags.records(at: path)
        let tag = try XCTUnwrap(tags.first)
        let tip = try await git("rev-parse", "HEAD")
        XCTAssertTrue(tag.matches("v1.0"))
        XCTAssertTrue(tag.matches("PROJECT"))
        XCTAssertTrue(tag.matches(String(tip.prefix(8))))
        XCTAssertFalse(tag.matches("v2.0"))
    }

    func testRecoveryIncludesSharedBackupAndWorktreeReflog() async throws {
        let tip = try await git("rev-parse", "HEAD")
        try await Git.saveRecovery(tip, at: path)
        try await git("commit", "--allow-empty", "-m", "A later step")
        let rows = try await RepositorySection.recovery.records(at: path)
        XCTAssertTrue(rows.contains { $0.key.hasPrefix("refs/branchy/recovery/") && $0.object == tip })
        XCTAssertTrue(rows.contains { $0.key.hasPrefix("HEAD@{") && $0.matches("later step") })
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
    }

    func testRemoteFilterDoesNotExposeEmbeddedCredentials() async throws {
        try await git("remote", "add", "origin", "https://username:secret@example.invalid/org/project?token=private")
        let remotes = try await RepositorySection.remotes.records(at: path)
        let row = try XCTUnwrap(remotes.first)
        XCTAssertTrue(row.matches("org/project"))
        XCTAssertFalse(row.matches("secret"))
        XCTAssertFalse(row.matches("private"))
    }
}
