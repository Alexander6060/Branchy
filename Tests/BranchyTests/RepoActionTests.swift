import XCTest

@testable import Branchy

final class RepoActionTests: XCTestCase {
    private var parent: URL!
    private var path: String { parent.appendingPathComponent("Local").path }
    private var remote: String { parent.appendingPathComponent("Remote.git").path }

    override func setUp() async throws {
        parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await git("init", "-b", "main")
        try await git("config", "core.hooksPath", "/dev/null")
        try await git("config", "user.name", "Branchy Tests")
        try await git("config", "user.email", "test@example.invalid")
        try await git("config", "commit.gpgSign", "false")
        try await git("config", "tag.gpgSign", "false")
        try await git("init", "--bare", "-b", "main", remote)
        try await git("remote", "add", "origin", remote)
        try await git("commit", "--allow-empty", "-m", "Initial")
    }

    override func tearDownWithError() throws {
        if let parent { try FileManager.default.removeItem(at: parent) }
    }

    @discardableResult private func git(_ args: String...) async throws -> String {
        try await Git.line(args, at: path)
    }

    private func load() async throws -> Repository { try await Repository.load(path: path, exclusions: []) }

    private func expectFailure(_ action: RepoAction, file: StaticString = #filePath, line: UInt = #line) async {
        do {
            _ = try await action.execute()
            XCTFail("Expected \(action.kind) to be refused", file: file, line: line)
        } catch { XCTAssertFalse(error.localizedDescription.isEmpty) }
    }

    func testQuickBranchFetchesMainWithoutTrackingOrChangingExistingBranches() async throws {
        try await git("push", "origin", "main")
        let first = try await git("rev-parse", "main")
        try await git("commit", "--allow-empty", "-m", "New remote commit")
        let tip = try await git("rev-parse", "main")
        try await git("push", "origin", "main")
        try await git("update-ref", "refs/remotes/origin/main", first)
        try await git("switch", "-c", "my-work", first)
        try await git("config", "branch.autoSetupMerge", "always")
        var action = RepoAction(.fromMain, try await load().trees[0])
        action.name = "feature/fresh"
        action.option = true
        _ = try await action.execute()
        let fresh = try await load()
        XCTAssertEqual(fresh.trees[0].branch, "feature/fresh")
        XCTAssertEqual(fresh.trees[0].head, tip)
        XCTAssertFalse(fresh.tracks(fresh.trees[0]))
        XCTAssertEqual(fresh.branches.first { $0.name == "my-work" }?.oid, first)
        XCTAssertEqual(fresh.remoteBranches.first { $0.name == "origin/main" }?.oid, tip)
    }

    func testQuickBranchHandlesMissingMainAndDirtyWorktreesWithoutFallback() async throws {
        var create = RepoAction(.fromMain, try await load().trees[0])
        create.name = "topic"
        create.option = true
        await expectFailure(create)
        try await git("push", "origin", "main")
        let note = path + "/draft"
        try "untouched".write(toFile: note, atomically: true, encoding: .utf8)
        await expectFailure(create)
        create.option = false
        _ = try await create.execute()
        let repo = try await load()
        XCTAssertEqual(repo.trees[0].branch, "main")
        XCTAssertEqual(repo.branches.first { $0.name == "topic" }?.oid, repo.trees[0].head)
        XCTAssertEqual(try String(contentsOfFile: note), "untouched")
    }

    func testDeletionFromBranchesRetainsTipAndProtectsOccupiedBranches() async throws {
        try await git("branch", "archive")
        let repo = try await load()
        let tree = repo.trees[0]
        var deletion = RepoAction(.delete, tree, source: "archive")
        deletion.bind(repo.branches.first { $0.name == "archive" })
        _ = try await deletion.execute()
        let saved = try await git("for-each-ref", "--format=%(objectname)", "refs/branchy/recovery")
        XCTAssertTrue(saved.contains(tree.head))
        var occupied = RepoAction(.delete, tree, source: "main")
        occupied.bind(repo.branches.first { $0.name == "main" })
        await expectFailure(occupied)
        let remaining = try await load()
        XCTAssertEqual(remaining.branches.map(\.name), ["main"])
    }

    func testDiscoveryAndIsolation() async throws {
        let worktree = parent.appendingPathComponent("Linked work").path
        try await git("worktree", "add", "-b", "topic", worktree)
        try await git("worktree", "add", "--detach", parent.appendingPathComponent("review").path)
        try await git("branch", "unused")
        try "draft".write(toFile: worktree + "/notes", atomically: true, encoding: .utf8)
        let progress = await Discovery.scan(roots: [parent.path], excluding: [remote]) { _ in }
        XCTAssertEqual(progress.found.count, 3)
        let batch = await Repository.open(progress.found, exclusions: [])
        let common = try batch.map { try $0.get().id }
        XCTAssertEqual(Set(common).count, 1)
        let repo = try await load()
        XCTAssertEqual(repo.trees.count, 3)
        XCTAssertEqual(repo.trees.filter(\.detached).count, 1)
        XCTAssertEqual(repo.trees.first?.changes, 0)
        XCTAssertEqual(repo.trees.first { $0.branch == "topic" }?.changes, 1)
        let linked = try await Repository.load(path: worktree, exclusions: [])
        XCTAssertEqual(repo.id, linked.id)
        XCTAssertEqual(repo.branches.count, 3)
        XCTAssertNil(repo.tree(for: try XCTUnwrap(repo.branches.first { $0.name == "unused" })))
        do {
            _ = try await Repository.load(path: path, exclusions: [path])
            XCTFail("Excluded project was inspected")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Excluded")) }
    }

    func testBranchAndWorktreeLifecycle() async throws {
        let start = try await load().trees[0]
        var add = RepoAction(.worktree, start)
        add.destination = parent.appendingPathComponent("Work folder").path
        add.name = "topic"
        _ = try await add.execute()
        var repo = try await load()
        let tree = try XCTUnwrap(repo.trees.first { $0.branch == "topic" })
        await expectFailure(RepoAction(.checkout, start, source: "topic"))
        _ = try await RepoAction(.lock, tree).execute()
        _ = try await RepoAction(.unlock, tree).execute()
        var move = RepoAction(.move, tree)
        move.destination = parent.path
        await expectFailure(move)
        move.destination = parent.appendingPathComponent("Moved").path
        _ = try await move.execute()
        repo = try await load()
        let moved = try XCTUnwrap(repo.trees.first { $0.branch == "topic" })
        _ = try await RepoAction(.remove, moved).execute()
        _ = try await RepoAction(.checkout, start, source: "topic").execute()
        let current = try await Git.currentBranch(path)
        XCTAssertEqual(current, "topic")
        await expectFailure(RepoAction(.tag, start, source: "HEAD"))
    }

    func testIgnoredFileIsPreserved() async throws {
        let file = path + "/.env"
        try await git("switch", "-c", "incoming")
        try "tracked".write(toFile: file, atomically: true, encoding: .utf8)
        try await git("add", "-f", ".env")
        try await git("commit", "-m", "Track file")
        try await git("switch", "main")
        try ".env\n".write(toFile: path + "/.git/info/exclude", atomically: true, encoding: .utf8)
        try "private".write(toFile: file, atomically: true, encoding: .utf8)
        let tree = try await load().trees[0]
        for kind in [RepoAction.Kind.checkout, .merge, .rebase, .branch] {
            var action = RepoAction(kind, tree, source: "incoming")
            action.name = "risky"
            action.option = kind == .branch
            await expectFailure(action)
            XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), "private")
        }
    }

    func testIgnoredFileIntroducedInMergeResult() async throws {
        try await git("switch", "-c", "topic")
        try await git("commit", "--allow-empty", "-m", "Topic")
        try await git("switch", "-c", "incoming", "main")
        try await git("commit", "--allow-empty", "-m", "Another tip")
        try await git("merge", "--no-commit", "--no-ff", "topic")
        let file = path + "/.env"
        try "tracked".write(toFile: file, atomically: true, encoding: .utf8)
        try await git("add", "-f", ".env")
        try await git("commit", "-m", "Merge and add file")
        try await git("switch", "main")
        try await git("commit", "--allow-empty", "-m", "Diverged")
        try ".env\n".write(toFile: path + "/.git/info/exclude", atomically: true, encoding: .utf8)
        try "private".write(toFile: file, atomically: true, encoding: .utf8)
        let tree = try await load().trees[0]
        for kind in [RepoAction.Kind.merge, .rebase] {
            await expectFailure(RepoAction(kind, tree, source: "refs/heads/incoming"))
            XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), "private")
        }
    }

    func testStaleDeletionAndExplicitPush() async throws {
        try await git("branch", "topic")
        try await git("config", "push.followTags", "true")
        try await git("tag", "-a", "v1", "-m", "tag")
        let repo = try await load()
        let tree = repo.trees[0]
        var push = RepoAction(.publish, tree, source: "topic")
        push.name = "topic"
        push.reviewedPush = try await .init(remote: "origin", at: path)
        push.bind(repo.refs.first { $0.name == "topic" })
        _ = try await push.execute()
        let tags = try await git("-C", remote, "tag", "--list")
        XCTAssertTrue(tags.isEmpty)
        let saved = try await load()
        let ref = try XCTUnwrap(saved.remoteBranches.first { $0.name == "origin/topic" })
        var remove = RepoAction(.deleteRemoteBranch, tree, source: "topic")
        remove.reviewedPush = push.reviewedPush
        remove.bind(ref)
        try await git("commit", "--allow-empty", "-m", "Someone else's commit")
        let newTip = try await git("rev-parse", "HEAD")
        try await git("push", "origin", "HEAD:refs/heads/scratch")
        try await git("-C", remote, "update-ref", "refs/heads/topic", newTip)
        try await git("reset", "--soft", tree.head)
        await expectFailure(remove)
        let actual = try await git("-C", remote, "rev-parse", "refs/heads/topic")
        XCTAssertEqual(actual, newTip)
    }

    func testPushDestinationCannotBeRedirected() async throws {
        let repo = try await load()
        var push = RepoAction(.publish, repo.trees[0], source: "main")
        push.name = "main"
        push.bind(repo.branches.first)
        push.reviewedPush = try await .init(remote: "origin", at: path)
        let other = parent.appendingPathComponent("Replacement.git").path
        try await git("init", "--bare", other)
        try await git("remote", "set-url", "--push", "origin", other)
        await expectFailure(push)
        let actual = try await git("-C", other, "branch", "--list")
        XCTAssertTrue(actual.isEmpty)
        try await git("remote", "set-url", "--add", "--push", "origin", remote)
        do {
            _ = try await RepoAction.PushDestination(remote: "origin", at: path)
            XCTFail("Multiple push URLs must be refused")
        } catch { XCTAssertTrue(error.localizedDescription.contains("single push URL")) }
    }

    func testPullMergeRebaseAndStash() async throws {
        try await git("push", "-u", "origin", "main")
        try await git("switch", "-c", "incoming")
        try await git("commit", "--allow-empty", "-m", "Update")
        try await git("push", "origin", "HEAD:main")
        try await git("switch", "main")
        _ = try await RepoAction(.pull, try await load().trees[0]).execute()
        let tip = try await git("log", "-1", "--format=%s")
        XCTAssertEqual(tip, "Update")
        try "local".write(toFile: path + "/draft", atomically: true, encoding: .utf8)
        var stash = RepoAction(.stash, try await load().trees[0])
        stash.option = true
        _ = try await stash.execute()
        let clean = try await git("status", "--porcelain")
        XCTAssertTrue(clean.isEmpty)
        var pop = RepoAction(.pop, try await load().trees[0], source: "stash@{0}")
        pop.expectedObject = try await git("rev-parse", "stash@{0}")
        _ = try await pop.execute()
        XCTAssertEqual(try String(contentsOfFile: path + "/draft", encoding: .utf8), "local")
        try await git("add", "draft")
        try await git("commit", "-m", "Save")
        try await git("switch", "incoming")
        try await git("commit", "--allow-empty", "-m", "Later")
        try await git("switch", "main")
        _ = try await RepoAction(.rebase, try await load().trees[0], source: "refs/heads/incoming").execute()
        let parent = try await git("log", "-1", "--format=%s", "HEAD^")
        XCTAssertEqual(parent, "Later")
        try await git("switch", "incoming")
        _ = try await RepoAction(.merge, try await load().trees[0], source: "refs/heads/main").execute()
        let merged = try await git("log", "-1", "--format=%s")
        XCTAssertEqual(merged, "Save")
    }

    func testRefChangedAfterPreview() async throws {
        try await git("tag", "main")
        let branch = try await Git.currentBranch(path)
        XCTAssertEqual(branch, "main")
        try await git("branch", "preview", "HEAD")
        let repo = try await load()
        var action = RepoAction(.delete, repo.trees[0], source: "preview")
        action.bind(repo.refs.first { $0.name == "preview" })
        try await git("commit", "--allow-empty", "-m", "Other")
        try await git("branch", "-f", "preview", "HEAD")
        try await git("reset", "--soft", repo.trees[0].head)
        await expectFailure(action)
    }

    func testPruneRechecksCandidates() async throws {
        let old = parent.appendingPathComponent("Lost")
        try await git("worktree", "add", "--detach", old.path)
        try FileManager.default.removeItem(at: old)
        var action = RepoAction(.prune, try await load().trees[0])
        action.reviewedPrune = try await action.pruneCandidates()
        XCTAssertEqual(action.reviewedPrune.count, 1)
        let second = parent.appendingPathComponent("Other")
        try await git("worktree", "add", "--detach", second.path)
        try FileManager.default.removeItem(at: second)
        await expectFailure(action)
        action.reviewedPrune = try await action.pruneCandidates()
        _ = try await action.execute()
        let fresh = try await load()
        XCTAssertEqual(fresh.trees.count, 1)
    }

    func testRemovePreservesDetachedTipsAndRejectsActiveRebase() async throws {
        let linked = parent.appendingPathComponent("Topic").path
        try await git("worktree", "add", "-b", "topic", linked)
        try await git("-C", linked, "commit", "--allow-empty", "-m", "Topic commit")
        _ = try await Git.run(
            ["rebase", "-i", "HEAD^"], at: linked,
            environment: ["GIT_SEQUENCE_EDITOR": "sed -i '' '1s/^pick/edit/'"])
        try await git("-C", linked, "commit", "--amend", "--allow-empty", "-m", "Unfinished edit")
        let active = try await load()
        var tree = try XCTUnwrap(active.trees.first { $0.detached })
        XCTAssertEqual(tree.operation, "rebase")
        tree.operation = nil  // Simulate a stale sheet. The check must consult the worktree.
        await expectFailure(RepoAction(.remove, tree))
        XCTAssertTrue(FileManager.default.fileExists(atPath: linked))
        try await git("-C", linked, "rebase", "--abort")
        try await git("-C", linked, "switch", "--detach")
        try await git("-C", linked, "commit", "--allow-empty", "-m", "Unreferenced")
        let fresh = try await load()
        let detached = try XCTUnwrap(fresh.trees.first { $0.detached })
        _ = try await RepoAction(.remove, detached).execute()
        let recovery = try await git("for-each-ref", "--format=%(objectname)", "refs/branchy/recovery/")
        XCTAssertEqual(recovery, detached.head)
    }

    func testDetachedRemovalRechecksBranchHeadAndLocalFiles() async throws {
        let linked = parent.appendingPathComponent("Review").path
        try await git("worktree", "add", "--detach", linked)
        let snapshot = try await load()
        let tree = try XCTUnwrap(snapshot.trees.first(where: \.detached))
        let remove = RepoAction(.remove, tree)
        try await git("-C", linked, "switch", "-c", "keep")
        await expectFailure(remove)
        try await git("-C", linked, "switch", "--detach")
        try await git("-C", linked, "commit", "--allow-empty", "-m", "Later commit")
        await expectFailure(remove)

        let updated = try await load()
        let fresh = try XCTUnwrap(updated.trees.first(where: \.detached))
        try await git("worktree", "lock", linked)
        await expectFailure(RepoAction(.remove, fresh))
        try await git("worktree", "unlock", linked)
        let file = linked + "/notes"
        try "keep".write(toFile: file, atomically: true, encoding: .utf8)
        await expectFailure(RepoAction(.remove, fresh))
        try await git("-C", linked, "add", "-f", "notes")
        await expectFailure(RepoAction(.remove, fresh))
        XCTAssertEqual(try String(contentsOfFile: file, encoding: .utf8), "keep")
    }

    func testDetachedCleanupPreservesBisectEvenIfHeadHasNotChanged() async throws {
        for i in 1...4 { try await git("commit", "--allow-empty", "-m", "Step \(i)") }
        let linked = parent.appendingPathComponent("Bisect").path
        try await git("worktree", "add", "--detach", linked, "main~2")
        let snapshot = try await load()
        let before = try XCTUnwrap(snapshot.trees.first(where: \.detached))
        try await git("-C", linked, "bisect", "start", "main", "main~4")
        let active = try await load()
        let during = try XCTUnwrap(active.trees.first(where: \.detached))
        XCTAssertEqual(during.head, before.head)
        XCTAssertEqual(during.changes, 0)
        XCTAssertNotNil(during.worktreeRemovalBlock)
        XCTAssertTrue(DetachedCleanup(active).candidates.isEmpty)
        await expectFailure(RepoAction(.remove, before))
        let log = try await git("-C", linked, "bisect", "log")
        XCTAssertTrue(log.contains("bisect start"))
        try await git("-C", linked, "bisect", "reset")
        let finished = try await load()
        XCTAssertEqual(DetachedCleanup(finished).candidates.count, 1)
    }

    func testDetachedRemovalRechecksIgnoredFilesCreatedByRecoveryHook() async throws {
        let linked = parent.appendingPathComponent("Review").path
        try await git("worktree", "add", "--detach", linked)
        try "secret\n".write(toFile: path + "/.git/info/exclude", atomically: true, encoding: .utf8)
        let hooks = parent.appendingPathComponent("hooks")
        try FileManager.default.createDirectory(at: hooks, withIntermediateDirectories: true)
        let hook = hooks.appendingPathComponent("reference-transaction")
        let script = """
            #!/bin/sh
            if [ "$1" = committed ] && grep -q 'refs/branchy/recovery/' ; then
                printf keep > secret
            fi
            """
        try script.write(to: hook, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path)
        try await git("config", "core.hooksPath", hooks.path)
        let snapshot = try await load()
        let tree = try XCTUnwrap(snapshot.trees.first(where: \.detached))
        await expectFailure(RepoAction(.remove, tree))
        XCTAssertEqual(try String(contentsOfFile: linked + "/secret", encoding: .utf8), "keep")
    }

    func testCleanupOnlyDeletesCleanDetachedLinksFromTheSnapshotAndReportsFailures() async throws {
        func folder(_ name: String) -> String { parent.appendingPathComponent(name).path }
        try await git("switch", "--detach")
        try await git("worktree", "add", "-b", "topic", folder("Topic"))
        for name in ["Alpha", "Beta", "Dirty", "Ignored", "Locked", "Switched", "Zulu"] {
            try await git("worktree", "add", "--detach", folder(name))
        }
        try await git("worktree", "lock", folder("Locked"))
        try "keep".write(toFile: folder("Dirty/notes"), atomically: true, encoding: .utf8)
        try "secret\n".write(toFile: path + "/.git/info/exclude", atomically: true, encoding: .utf8)
        try "keep".write(toFile: folder("Ignored/secret"), atomically: true, encoding: .utf8)
        try await git("-C", folder("Zulu"), "commit", "--allow-empty", "-m", "Unreferenced")
        let snapshot = try await Repository.load(path: path, exclusions: [folder("Beta")])
        let cleanup = DetachedCleanup(snapshot)
        let eligible = ["Alpha", "Ignored", "Switched", "Zulu"]
        XCTAssertEqual(cleanup.candidates.map(\.path), eligible.map { Discovery.canonical(folder($0)) })
        try await git("-C", folder("Switched"), "switch", "-c", "new-branch")
        try await git("worktree", "add", "--detach", folder("Late"))

        let report = await cleanup.execute()
        XCTAssertEqual(report.removed, 2)
        XCTAssertEqual(report.failures.count, 2)
        XCTAssertTrue(report.failures.contains { $0.contains("/Ignored") && $0.contains("ignored") })
        XCTAssertTrue(report.failures.contains { $0.contains("/Switched") && $0.contains("branch changed") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder("Alpha")))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder("Zulu")))
        let remaining = try await load()
        let expected = ["Beta", "Dirty", "Ignored", "Late", "Local", "Locked", "Switched", "Topic"]
        XCTAssertEqual(Set(remaining.trees.map(\.path)), Set(expected.map { Discovery.canonical(folder($0)) }))
        let recovery = try await git("for-each-ref", "--format=%(objectname)", "refs/branchy/recovery")
        let removed = cleanup.candidates.filter { $0.path.hasSuffix("/Alpha") || $0.path.hasSuffix("/Zulu") }
        XCTAssertEqual(Set(recovery.components(separatedBy: "\n")), Set(removed.map(\.head)))
    }

    func testRedirectedWorktreePointerRequiresNewApproval() async throws {
        let linked = parent.appendingPathComponent("One").path
        let other = parent.appendingPathComponent("Two").path
        try await git("worktree", "add", "--detach", linked)
        try await git("worktree", "add", "--detach", other)
        let repo = try await load()
        let saved = try XCTUnwrap(repo.trees.first { $0.path == Discovery.canonical(linked) }?.identity)
        let original = await Repository.open([saved.path], exclusions: [], approvals: [saved.path: saved])
        XCTAssertEqual(try original[0].get().id, repo.id)
        let newPointer = try Data(contentsOf: URL(fileURLWithPath: other + "/.git"))
        let file = try FileHandle(forWritingTo: URL(fileURLWithPath: linked + "/.git"))
        try file.truncate(atOffset: 0)
        try file.write(contentsOf: newPointer)
        try file.close()
        XCTAssertThrowsError(try saved.verify())
        let startup = await Repository.open([saved.path], exclusions: [], approvals: [saved.path: saved])
        XCTAssertThrowsError(try startup[0].get())
    }

    func testLinkedApprovalSurvivesRedirectionAndRepeatedRefresh() async throws {
        let linked = parent.appendingPathComponent("One").path
        let other = parent.appendingPathComponent("Two").path
        try await git("worktree", "add", "-b", "first", linked)
        try await git("worktree", "add", "-b", "second", other)
        let repo = try await load()
        let saved = try XCTUnwrap(repo.trees.first { $0.branch == "first" }?.identity)
        let redirected = try Data(contentsOf: URL(fileURLWithPath: other + "/.git"))
        try redirected.write(to: URL(fileURLWithPath: linked + "/.git"))
        let results = await Repository.open([repo.defaultPath], exclusions: [], approvals: repo.approvals)
        var reopened = try results[0].get()
        for _ in 0..<3 {
            let rejected = try XCTUnwrap(reopened.trees.first { $0.path == saved.path })
            XCTAssertNotNil(rejected.unavailable)
            XCTAssertEqual(rejected.identity, saved)
            XCTAssertEqual(reopened.trees.filter(\.ready).count, 2)
            reopened = try await reopened.reloaded(exclusions: [])
        }
    }

    func testExcludingAndRestoringLinkedCheckoutKeepsApproval() async throws {
        let linked = parent.appendingPathComponent("Linked").path
        try await git("worktree", "add", "-b", "topic", linked)
        let repo = try await load()
        let alternate = try await repo.reloaded(exclusions: [linked])
        XCTAssertEqual(alternate.trees.filter(\.ready).map(\.branch), ["main"])
        XCTAssertEqual(alternate.approvals, repo.approvals)
        let restored = try await alternate.reloaded(exclusions: [])
        XCTAssertEqual(restored.trees.filter(\.ready).count, 2)
    }

    func testReplacementCheckoutAtSameHeadIsRefused() async throws {
        let repo = try await load()
        let old = parent.appendingPathComponent("Old")
        try FileManager.default.moveItem(atPath: path, toPath: old.path)
        _ = try await Git.run(["clone", "--", old.path, path], at: parent.path)
        let saved = try XCTUnwrap(repo.trees[0].identity)
        let startup = await Repository.open([saved.path], exclusions: [], approvals: [saved.path: saved])
        XCTAssertThrowsError(try startup[0].get())
        var action = RepoAction(.tag, repo.trees[0])
        action.name = "refuse"
        await expectFailure(action)
    }

    func testGitDirectoryLookupPreservesEmbeddedNewlines() async throws {
        let moved = parent.appendingPathComponent("line\nbreak")
        try FileManager.default.moveItem(atPath: path, toPath: moved.path)
        let repo = try await Repository.load(path: moved.path, exclusions: [])
        let refreshed = try await repo.reloaded(exclusions: [])
        XCTAssertEqual(refreshed.id, Discovery.canonical(moved.path + "/.git"))
        XCTAssertEqual(refreshed.trees.first?.identity?.admin, refreshed.id)
        XCTAssertEqual(refreshed.trees.first?.ready, true)
    }

    func testCancellationWakesTheCommandWaitingForExit() async throws {
        let job = Task { try await Command.run("/bin/sleep", ["2"], at: path) }
        try await Task.sleep(for: .milliseconds(50))
        job.cancel()
        do {
            _ = try await job.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testBoundedCommandOutputAndExclusiveDownload() async throws {
        let data = Data(repeating: 65, count: 260000) + Data("END".utf8)
        let prefix = try await Command.run("/bin/cat", [], at: path, input: data, output: .prefix(65_537))
        XCTAssertEqual(prefix, data.prefix(65_537))
        let tail = try await Command.run("/bin/cat", [], at: path, input: data, output: .tail(3))
        XCTAssertEqual(tail, Data("END".utf8))
        let item = parent.appendingPathComponent("out.zip")
        _ = try await Command.run("/bin/cat", [], at: path, input: data, output: .file(item))
        do {
            _ = try await Command.run("/bin/cat", [], at: path, input: Data(), output: .file(item))
            XCTFail("Existing file was overwritten")
        } catch { XCTAssertEqual(try Data(contentsOf: item), data) }
    }
}
