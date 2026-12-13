import XCTest

@testable import Branchy

private struct HistoryFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var path: String { root.path }
    init() async throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try await git("init", "-b", "main")
        try await git("config", "core.hooksPath", "/dev/null")
        try await git("config", "user.name", "History Test")
        try await git("config", "user.email", "history@example.test")
        try await git("config", "commit.gpgSign", "false")
        try await git("config", "tag.gpgSign", "false")
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func git(_ args: String...) async throws -> String { try await Git.line(args, at: path) }

    @discardableResult
    func commit(_ name: String, content: String = "text\n") async throws -> String {
        try Data(content.utf8).write(to: root.appendingPathComponent(name))
        try await git("add", "-A")
        try await git("commit", "-m", name)
        return try await git("rev-parse", "HEAD")
    }

    func operation(_ kind: HistoryOperation.Kind, at index: Int) async throws -> HistoryOperation {
        let graph = try await HistoryGraph.read(at: path, filter: HistoryFilter(ref: "HEAD"))
        return HistoryOperation(
            path: path, branch: "main", head: graph.tips.head, commit: graph.rows[index].commit, kind: kind)
    }
}

final class HistoryTests: XCTestCase {
    func testHistoryFieldsStayAlignedAcrossMergeAndRootCommits() throws {
        let merge = ["M", "A B", "Mira", "mira@example.test", "120", "Merge\tupdates"]
        let root = ["A", "", "Eli", "eli@example.test", "60", ""]
        let records = (merge + root).joined(separator: "\0") + "\0"
        let commits = try HistoryCommit.parse(records)
        XCTAssertEqual(commits.map(\.id), ["M", "A"])
        XCTAssertEqual(commits.map(\.parents), [["A", "B"], []])
        XCTAssertEqual(commits.map(\.author), ["Mira", "Eli"])
        XCTAssertEqual(commits.map(\.email), ["mira@example.test", "eli@example.test"])
        XCTAssertEqual(commits.map { $0.date.timeIntervalSince1970 }, [120, 60])
        XCTAssertEqual(commits.map(\.subject), ["Merge\tupdates", "Untitled commit"])
        XCTAssertThrowsError(try HistoryCommit.parse(String(records.dropLast())))
    }

    func testInspectorKeepsShortMessagesAndBoundsLongOnes() {
        let body = "One\r\nTwo\r\nThree"
        let short = HistoryMessagePreview(subject: "Title", body: body)
        XCTAssertEqual(short.body, body)
        XCTAssertFalse(short.shortened)
        let long = HistoryMessagePreview(subject: String(repeating: "A", count: 1000), body: body + "\r\nFour")
        XCTAssertEqual(long.subject.count, 81)
        XCTAssertEqual(long.body, body + "…")
        XCTAssertTrue(long.shortened)
        let paragraph = HistoryMessagePreview(subject: "Title", body: String(repeating: "B", count: 10_000))
        XCTAssertEqual(paragraph.body.count, 121)
        XCTAssertTrue(paragraph.shortened)
    }

    func testStableLanesAtOctopusMergeAndMultipleRoots() {
        var layout = HistoryLayout()
        let merge = layout.place(id: "M", parents: ["A", "B", "C"])
        XCTAssertEqual(merge.outgoing, [0, 1, 2])
        let left = layout.place(id: "B", parents: ["Z"])
        XCTAssertEqual(left.through, [0, 2])
        let right = layout.place(id: "C", parents: ["Z"])
        XCTAssertEqual(right.outgoing, [1])
        XCTAssertEqual(layout.place(id: "A", parents: ["Z"]).outgoing, [1])
        XCTAssertEqual(layout.place(id: "Z", parents: []).lane, 1)
        XCTAssertEqual(layout.pending.count, 0)
        XCTAssertEqual(layout.place(id: "other", parents: []).lane, 0)
        let omitted = layout.place(id: "filtered", parents: ["A"], filtered: true)
        XCTAssertTrue(omitted.omitted)
        XCTAssertTrue(omitted.outgoing.isEmpty)
    }

    @MainActor func testNewFocusSupersedesPendingWorktreeRead() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        let base = try await repo.commit("base")
        let linked = repo.root.appendingPathComponent("linked").path
        try await repo.git("worktree", "add", "-b", "topic", linked)
        try await repo.git("commit", "--allow-empty", "-m", "main only")

        let session = HistorySession()
        defer { session.close() }
        func waitForRead() async throws {
            let deadline = ContinuousClock.now + .seconds(10)
            while session.loading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
            XCTAssertFalse(session.loading)
            XCTAssertNil(session.error)
        }
        let main = HistorySession.Target(path: repo.path, branch: "main", revision: 0, focus: nil)
        session.show(main)
        try await waitForRead()
        session.selected = base

        // Both choices arrive on the same main actor turn, before the first read can finish.
        session.show(.init(path: linked, branch: "topic", revision: 0, focus: "refs/heads/main"))
        XCTAssertTrue(session.loading)
        XCTAssertEqual(session.displayed, main)
        session.show(.init(path: linked, branch: "topic", revision: 0, focus: "refs/heads/topic"))
        try await waitForRead()
        XCTAssertEqual(session.displayed?.path, linked)
        XCTAssertEqual(session.graph.filter.ref, "refs/heads/topic")
        XCTAssertEqual(session.graph.rows.map(\.id), [base])

        session.show(main)
        try await waitForRead()
        XCTAssertEqual(session.graph.filter, HistoryFilter())
        XCTAssertEqual(session.selected, base)
    }

    func testDetachedWorktreeTagAndRemoteHistoryAcrossPages() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        let unborn = try await HistoryGraph.read(at: repo.path, filter: HistoryFilter())
        XCTAssertTrue(unborn.rows.isEmpty)
        let root = try await repo.commit("base")
        try await repo.git("tag", "-a", "-m", "tag", "release", root)
        try await repo.git("worktree", "add", "--detach", "linked", "HEAD")
        try await repo.git("-C", "linked", "commit", "--allow-empty", "-m", "Detached work")
        let detached = try await repo.git("-C", "linked", "rev-parse", "HEAD")
        try await repo.git("commit", "--allow-empty", "-m", "Other tip")
        let other = try await repo.git("rev-parse", "HEAD")
        try await repo.git("update-ref", "refs/remotes/origin/topic", other)
        try await repo.git("reset", "--hard", root)
        try await repo.git("commit", "--allow-empty", "-m", "Recovered")
        try await repo.git("update-ref", "refs/branchy/recovery/sample", "HEAD")
        try await repo.git("reset", "--hard", root)
        let first = try await HistoryGraph.read(at: repo.path, filter: HistoryFilter(), limit: 1)
        XCTAssertTrue(first.more)
        let result = try await first.nextPage(at: repo.path, limit: 2)
        let all = try await HistoryGraph.read(at: repo.path, filter: HistoryFilter())
        XCTAssertEqual(result.rows.map(\.graph), all.rows.map(\.graph))
        XCTAssertEqual(first.id, result.id)
        XCTAssertNotEqual(result.id, all.id)
        XCTAssertEqual(result.index(of: all.rows[1].id), 1)
        XCTAssertNil(first.index(of: all.rows[1].id))
        let firstID = try XCTUnwrap(first.rows.first?.id)
        XCTAssertNil(first.entry(firstID, offset: 1))
        XCTAssertEqual(result.entry(firstID, offset: 1)?.id, all.rows[1].id)
        XCTAssertEqual(result.entry(all.rows[1].id, offset: -1)?.id, firstID)
        XCTAssertNil(result.entry(firstID, offset: -1))
        XCTAssertNil(result.entry("unknown"))
        XCTAssertFalse(result.more)
        XCTAssertEqual(Set(result.rows.map(\.id)), [root, other, detached])
        XCTAssertTrue(result.rows.last?.refs.contains { $0.kind == .tag && $0.name == "release" } == true)
        XCTAssertTrue(result.rows.first { $0.id == detached }?.worktrees.first?.detached == true)
        let filtered = try await HistoryGraph.read(
            at: repo.path, filter: HistoryFilter(message: "detached", author: "history"))
        XCTAssertEqual(filtered.rows.map(\.id), [detached])
        XCTAssertTrue(filtered.rows[0].graph.omitted)
        XCTAssertEqual(result.tips.head, root)
        let exact = try await HistoryGraph.read(
            at: repo.path, filter: HistoryFilter(message: String(detached.prefix(12))))
        XCTAssertEqual(exact.rows.map(\.id), [detached])
        let scoped = try await HistoryGraph.read(at: repo.path, filter: HistoryFilter(ref: "HEAD", message: detached))
        XCTAssertTrue(scoped.rows.isEmpty)
    }

    func testRenameBinaryAndLiteralPathDiff() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        let path = ":(glob)*\tfile\nname"
        let original = try await repo.commit(path)
        let first = HistoryDelta(base: nil, target: original)
        let files = try await first.files(at: repo.path)
        let file = try XCTUnwrap(files.first)
        XCTAssertEqual(file.path, path)
        XCTAssertEqual(file.additions, 1)
        let patch = try await first.preview(file, at: repo.path, style: .unified, ignoreSpaces: false, full: false)
        XCTAssertTrue(patch.text.contains("+text"))
        let blame = try await first.preview(file, at: repo.path, style: .blame, ignoreSpaces: false, full: false)
        XCTAssertTrue(blame.text.contains("History Test"))
        try await repo.git("--literal-pathspecs", "mv", "--", path, "renamed")
        let target = try await repo.commit("binary", content: "image\0data")
        let delta = HistoryDelta(base: original, target: target)
        let changes = try await delta.files(at: repo.path)
        XCTAssertEqual(changes.first { $0.code == "R" }?.paths, [path, "renamed"])
        XCTAssertEqual(changes.first { $0.path == "binary" }?.binary, true)
        let history = try await HistoryGraph.read(at: repo.path, filter: HistoryFilter(file: "binary"))
        XCTAssertEqual(history.rows.map(\.id), [target])
    }

    func testResetRevalidatesIndexAndHeadAndSavesRecoveryRef() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        let first = try await repo.commit("one")
        let tip = try await repo.commit("two")
        var reset = try await repo.operation(.reset, at: 1)
        reset.reset = .hard
        try Data("do not lose".utf8).write(to: repo.root.appendingPathComponent("two"))
        try await repo.git("add", "two")
        do {
            _ = try await reset.perform()
            XCTFail("Staged changes must block the reset")
        } catch {}
        let staged = try await repo.git("show", ":two")
        XCTAssertEqual(staged, "do not lose")
        try await repo.git("restore", "--source=HEAD", "--staged", "--worktree", "two")
        _ = try await reset.perform()
        let saved = try await repo.git("for-each-ref", "--format=%(objectname)", "refs/branchy/recovery")
        XCTAssertEqual(saved, tip)
        let head = try await repo.git("rev-parse", "HEAD")
        XCTAssertEqual(head, first)
        do {
            _ = try await reset.perform()
            XCTFail("HEAD changed")
        } catch {}
    }

    func testInteractiveRebaseSurvivesEditStopAndPreservesRewordLiterally() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        let base = try await repo.commit("base")
        for name in ["first", "second", "third", "fourth", "fifth", "sixth"] { try await repo.commit(name) }
        var rebase = try await repo.operation(.rebase, at: 6)
        let head = try XCTUnwrap(rebase.head)
        rebase.steps = try await HistoryStep.range(after: base, through: head, at: repo.path)
        rebase.steps.swapAt(0, 1)
        rebase.steps[0].action = .edit
        rebase.steps[1].action = .reword
        rebase.steps[1].message = "Title $(echo literal)\n\nBody with 'quotes' and \"spaces\""
        rebase.steps[2].action = .squash
        rebase.steps[3].action = .fixup
        rebase.steps[4].action = .drop
        let output = try await rebase.perform()
        XCTAssertTrue(output.contains("paused"))
        try await repo.git("rebase", "--continue")
        let messages = try await repo.git("log", "--reverse", "--format=%s", "\(base)..HEAD")
        XCTAssertEqual(messages, "second\nTitle $(echo literal)\nsixth")
        let files = try await repo.git("ls-files")
        XCTAssertEqual(Set(files.split(separator: "\n")), ["base", "first", "second", "third", "fourth", "sixth"])
        let saved = try await repo.git("for-each-ref", "--format=%(objectname)", "refs/branchy/recovery")
        XCTAssertEqual(saved, head)
    }

    func testSkippingConflictedRewordLeavesOriginalBaseIntact() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        let base = try await repo.commit("file", content: "0\n")
        try await repo.commit("file", content: "1\n")
        let tip = try await repo.commit("file", content: "2\n")
        var rebase = try await repo.operation(.rebase, at: 2)
        rebase.steps = try await HistoryStep.range(after: base, through: tip, at: repo.path)
        rebase.steps[0].action = .drop
        rebase.steps[1].action = .reword
        rebase.steps[1].message = "This belongs only to the skipped commit"
        do {
            _ = try await rebase.perform()
            XCTFail("Dropping the intermediate change should cause a conflict")
        } catch {
            let conflict = try await repo.git("diff", "--name-only", "--diff-filter=U")
            XCTAssertEqual(conflict, "file")
        }
        try await repo.git("rebase", "--skip")
        let head = try await repo.git("rev-parse", "HEAD")
        XCTAssertEqual(head, base)
    }

    func testBranchAndTagOnlyCreateRefs() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        let base = try await repo.commit("base")
        let tip = try await repo.commit("tip")
        for kind in [HistoryOperation.Kind.branch, .tag] {
            var create = try await repo.operation(kind, at: 1)
            create.name = kind == .tag ? "v1" : "feature/work"
            _ = try await create.perform()
            let target = try await repo.git("rev-parse", create.name)
            XCTAssertEqual(target, base)
        }
        let current = try await repo.git("rev-parse", "HEAD")
        XCTAssertEqual(current, tip)
    }

    func testCherryPickAndRevertKeepTheCurrentBranch() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        try await repo.commit("base")
        try await repo.git("switch", "-c", "topic")
        try await repo.commit("feature")
        let source = try await repo.operation(.cherryPick, at: 0).commit
        try await repo.git("switch", "main")
        let main = try await repo.commit("other")
        let pick = HistoryOperation(path: repo.path, branch: "main", head: main, commit: source, kind: .cherryPick)
        _ = try await pick.perform()
        let picked = try await repo.git("ls-files")
        XCTAssertEqual(picked, "base\nfeature\nother")
        let revert = try await repo.operation(.revert, at: 0)
        _ = try await revert.perform()
        let reverted = try await repo.git("ls-files")
        XCTAssertEqual(reverted, "base\nother")
        let branch = try await repo.git("branch", "--show-current")
        XCTAssertEqual(branch, "main")
    }

    func testHardResetPreservesAssumedUnchangedEditsEvenOutsideDiff() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        try await repo.commit("local")
        let head = try await repo.commit("other")
        try await repo.git("update-index", "--assume-unchanged", "local")
        let file = repo.root.appendingPathComponent("local")
        try Data("keep".utf8).write(to: file)
        var reset = try await repo.operation(.reset, at: 1)
        reset.reset = .hard
        do {
            _ = try await reset.perform()
            XCTFail("A hard reset can replace even files outside the affected diff.")
        } catch { XCTAssertTrue(error.localizedDescription.contains("assume-unchanged")) }
        let after = try await repo.git("rev-parse", "HEAD")
        XCTAssertEqual(after, head)
        XCTAssertEqual(try Data(contentsOf: file), Data("keep".utf8))
    }

    func testHardResetRejectsIgnoredFileThatWouldBeOverwritten() async throws {
        let repo = try await HistoryFixture()
        defer { repo.remove() }
        try await repo.commit("local")
        try await repo.git("rm", "local")
        try await repo.commit(".gitignore", content: "local\n")
        let file = repo.root.appendingPathComponent("local")
        try Data("keep".utf8).write(to: file)
        var reset = try await repo.operation(.reset, at: 1)
        reset.reset = .hard
        do {
            _ = try await reset.perform()
            XCTFail("An ignored file would be overwritten")
        } catch { XCTAssertTrue(error.localizedDescription.contains("ignored file")) }
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "keep")
    }
}
