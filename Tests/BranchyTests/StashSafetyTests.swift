import XCTest

@testable import Branchy

final class StashSafetyTests: XCTestCase {
    private var root: URL!
    private var path: String { root.appendingPathComponent("main").path }
    private let stash = "stash@{0}"

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await git("init", "-b", "main")
        try await git("config", "core.hooksPath", "/dev/null")
        try await git("config", "user.name", "Branchy Tests")
        try await git("config", "user.email", "test@example.invalid")
        try await git("config", "commit.gpgSign", "false")
        try await git("config", "stash.index", "false")
        try write("base", to: "file")
        try await git("add", "file")
        try await git("commit", "-m", "Base")
    }

    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
    }

    @discardableResult private func git(_ args: String...) async throws -> String {
        try await Git.line(args, at: path)
    }

    private func write(_ text: String, to file: String) throws {
        try text.write(toFile: path + "/" + file, atomically: true, encoding: .utf8)
    }

    private func stashAction(_ kind: RepoAction.Kind) async throws -> RepoAction {
        let repo = try await Repository.load(path: path, exclusions: [])
        var action = RepoAction(kind, repo.trees[0], source: stash)
        action.expectedObject = try await git("rev-parse", stash)
        return action
    }

    private func assertIgnoredFileProtected() async throws {
        try write(".env\n", to: ".git/info/exclude")
        try write("private", to: ".env")
        let oid = try await git("rev-parse", stash)
        for kind in [RepoAction.Kind.apply, .pop] {
            let action = try await stashAction(kind)
            do {
                _ = try await action.execute()
                XCTFail("An ignored file must block \(kind.rawValue)")
            } catch {
                XCTAssertTrue(error.localizedDescription.contains("ignored file"), error.localizedDescription)
            }
            XCTAssertEqual(try String(contentsOfFile: path + "/.env", encoding: .utf8), "private")
            let remaining = try await git("rev-parse", stash)
            let status = try await git("status", "--porcelain")
            XCTAssertEqual(remaining, oid)
            XCTAssertTrue(status.isEmpty)
        }
    }

    func testStashCannotOverwriteIgnoredFile() async throws {
        try write("incoming", to: ".env")
        try await git("add", "-f", ".env")
        try await git("stash", "push")
        try await assertIgnoredFileProtected()
    }

    func testIgnoredFileProtectedEvenWhenOnlyStashIndexContainsIt() async throws {
        try write("index only", to: ".env")
        try await git("add", "-f", ".env")
        try FileManager.default.removeItem(atPath: path + "/.env")
        try await git("stash", "push")
        try await assertIgnoredFileProtected()
    }

    func testStashedUntrackedFileCannotOverwriteIgnoredFile() async throws {
        try write("untracked", to: ".env")
        try await git("stash", "push", "--include-untracked")
        try await assertIgnoredFileProtected()
    }

    func testApplyAndPopRestoreTheStagedVersionWhenWorkingFileMatchesBase() async throws {
        try write("only in index", to: "file")
        try await git("add", "file")
        try write("base", to: "file")
        try await git("stash", "push")
        for kind in [RepoAction.Kind.apply, .pop] {
            let action = try await stashAction(kind)
            _ = try await action.execute()
            let staged = try await git("show", ":file")
            let remaining = try await git("stash", "list")
            XCTAssertEqual(staged, "only in index")
            XCTAssertEqual(try String(contentsOfFile: path + "/file", encoding: .utf8), "base")
            XCTAssertEqual(remaining.isEmpty, kind == .pop)
            if kind == .apply { try await git("restore", "--staged", "--", "file") }
        }
    }

    func testPopRefusesRenumberedStash() async throws {
        try write("first", to: "file")
        try await git("stash", "push")
        let action = try await stashAction(.pop)
        try write("second", to: "file")
        try await git("stash", "push")
        let before = try await git("stash", "list", "--format=%H")
        do {
            _ = try await action.execute()
            XCTFail("A renumbered stash must not be popped")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed")) }
        let after = try await git("stash", "list", "--format=%H")
        XCTAssertEqual(after, before)
        XCTAssertEqual(try String(contentsOfFile: path + "/file", encoding: .utf8), "base")
    }

    func testPopKeepsStashWhenApplicationConflicts() async throws {
        try write("stashed\n", to: "file")
        try await git("stash", "push")
        let oid = try await git("rev-parse", stash)
        try write("committed\n", to: "file")
        try await git("commit", "-am", "Diverged")
        let action = try await stashAction(.pop)
        do {
            _ = try await action.execute()
            XCTFail("A conflict must stop the pop before deletion")
        } catch {
            let status = try await git("status", "--porcelain")
            XCTAssertEqual(status, "UU file")
        }
        let remaining = try await git("rev-parse", stash)
        XCTAssertEqual(remaining, oid)
    }

    private func linkedCheckout() async throws -> Checkout {
        try await git("worktree", "add", "-b", "linked", root.appendingPathComponent("linked").path)
        let repo = try await Repository.load(path: path, exclusions: [])
        return try XCTUnwrap(repo.trees.first { $0.branch == "linked" })
    }

    func testWorktreeRemovalProtectsFilesHiddenFromStatus() async throws {
        let linked = try await linkedCheckout()
        let file = linked.path + "/file"
        for flag in ["assume-unchanged", "skip-worktree"] {
            try await git("-C", linked.path, "update-index", "--" + flag, "file")
            try flag.write(toFile: file, atomically: true, encoding: .utf8)
            let status = try await git("-C", linked.path, "status", "--porcelain", "--ignored")
            XCTAssertTrue(status.isEmpty)
            do {
                _ = try await RepoAction(.remove, linked).execute()
                XCTFail("Hidden edits must block removal")
            } catch { XCTAssertTrue(error.localizedDescription.contains(flag), error.localizedDescription) }
            XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), flag)
            try await git("-C", linked.path, "update-index", "--no-" + flag, "file")
            try await git("-C", linked.path, "restore", "--", "file")
        }
    }

    func testDivergedMergeAndStashProtectHiddenLocalEdits() async throws {
        try await git("switch", "-c", "topic")
        try write("incoming", to: "file")
        try await git("commit", "-am", "Incoming")
        try await git("switch", "main")
        try write("different", to: "other")
        try await git("add", "other")
        try await git("commit", "-m", "Diverge")
        try await git("update-index", "--assume-unchanged", "file")
        try write("unsaved", to: "file")
        let tree = try await Repository.load(path: path, exclusions: []).trees[0]
        XCTAssertEqual(tree.changes, 0)
        for kind in [RepoAction.Kind.merge, .stash] {
            if kind == .stash {
                try write("pending", to: "other")
                try await git("add", "other")
            }
            do {
                _ = try await RepoAction(kind, tree, source: "topic").execute()
                XCTFail("Expected hidden edits to block \(kind.rawValue)")
            } catch { XCTAssertTrue(error.localizedDescription.contains("assume-unchanged")) }
            XCTAssertEqual(try String(contentsOfFile: path + "/file", encoding: .utf8), "unsaved")
        }
        let stashes = try await git("stash", "list")
        XCTAssertTrue(stashes.isEmpty)
        let staged = try await git("show", ":other")
        XCTAssertEqual(staged, "pending")
    }

    func testAbsentSparseFileDoesNotBlockRemoval() async throws {
        let linked = try await linkedCheckout()
        try await git("-C", linked.path, "update-index", "--skip-worktree", "file")
        try FileManager.default.removeItem(atPath: linked.path + "/file")
        _ = try await RepoAction(.remove, linked).execute()
        XCTAssertFalse(FileManager.default.fileExists(atPath: linked.path))
    }
}
