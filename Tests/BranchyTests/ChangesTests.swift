import Foundation
import XCTest

@testable import Branchy

private struct ChangesFixture {
    let root: URL
    var path: String { root.path }

    init() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        try await git("init", "-b", "main")
        try await git("config", "core.hooksPath", "/dev/null")
        try await git("config", "user.name", "Branchy Test")
        try await git("config", "user.email", "branchy@example.test")
        try await git("config", "commit.gpgSign", "false")
        try await git("config", "core.autocrlf", "false")
        try await git("config", "rerere.enabled", "false")
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    func git(_ args: String...) async throws -> String { try await Git.run(args, at: path) }

    func write(_ text: String, name: String = "file") throws {
        try Data(text.utf8).write(to: root.appendingPathComponent(name))
    }

    func snapshot() async throws -> ChangesSnapshot { try await ChangesSnapshot.read(at: path) }

    func seed(_ text: String, name: String = "file") async throws {
        try write(text, name: name)
        try await git("add", "-A")
        try await git("commit", "-m", "Seed")
    }

    func conflict(delete: Bool = false) async throws -> ChangesSnapshot {
        try await seed("base\n")
        try await git("switch", "-c", "topic")
        try write("topic\n")
        try await git("commit", "-am", "Topic")
        try await git("switch", "main")
        if delete { try await git("rm", "--", "file") } else { try write("current\n") }
        try await git("commit", "-am", "Main")
        do {
            try await git("merge", "topic")
            XCTFail("Expected a merge conflict")
        } catch {}
        return try await snapshot()
    }
}

final class ChangesTests: XCTestCase {
    func testSelectionTracksExactFileAcrossRefreshAndStaging() throws {
        let prefix = "# branch.oid (initial)\0# branch.head main\0"
        let changes = try ChangeSet(porcelain: prefix + "? café\0? cafe\u{301}\0")
        let chosen = changes.files[1]
        XCTAssertEqual(changes.file(chosen.id)?.id, chosen.id)
        XCTAssertEqual(changes.selection(after: chosen), chosen.id)
        let staged = try ChangeSet(porcelain: prefix + "? café\0" + "1 A. N... 000000 100644 100644 a b cafe\u{301}\0")
        XCTAssertEqual(staged.selection(after: chosen), staged.group(.staged).first?.id)
        XCTAssertEqual(staged.selection(after: nil), staged.group(.staged).first?.id)
        XCTAssertNil(try ChangeSet(porcelain: prefix).selection(after: chosen))
    }

    func testFileHistoryPinsSelectedPatchAcrossRenamesAndNewCommits() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try await repo.seed("original\n")
        try await repo.git("mv", "file", "renamed")
        try await repo.git("commit", "-m", "Rename")
        let head = try await repo.snapshot().changes.head
        let history = FileHistory(path: repo.path, file: "renamed", head: head)
        let list = try await history.commits(expanded: false)
        XCTAssertEqual(list.map(\.subject), ["Rename", "Seed"])
        let seed = try XCTUnwrap(list.last)
        try repo.write("new version\n", name: "renamed")
        try await repo.git("commit", "-am", "New version")
        XCTAssertEqual(seed.name, "file")
        let patch = try await history.patch(for: seed)
        XCTAssertTrue(patch.contains("+original"))
        XCTAssertFalse(patch.contains("new version"))
        let rename = try XCTUnwrap(list.first)
        let renaming = try await history.patch(for: rename)
        XCTAssertTrue(renaming.contains("rename from file"))
    }

    func testStatusPreservesWhitespaceAndIndependentIndex() throws {
        let status =
            "# branch.oid (initial)\0# branch.head main\0"
            + "2 RM N... 100644 100644 100644 a b R100 new\nname\0old\tname\0"
            + "1 .M N... 100644 100644 100644 a a  space \0? -x\0"
        let changes = try ChangeSet(porcelain: status)
        XCTAssertNil(changes.head)
        XCTAssertEqual(changes.group(.staged).first?.paths, ["old\tname", "new\nname"])
        XCTAssertEqual(changes.group(.unstaged).map(\.path), ["new\nname", " space "])
        XCTAssertEqual(changes.group(.unstaged).first?.paths, ["new\nname"])
        XCTAssertEqual(changes.group(.untracked).first?.path, "-x")
    }

    func testStatusCountIgnoresRenameSourceAndKeepsConflictAndUpstreamCounts() {
        var checkout = Checkout(path: "/repo")
        checkout.applyStatus(
            "# branch.head main\0# branch.ab +17 -8\0"
                + "2 R. N... 100644 100644 100644 a b R100 café\0u old\nname\0"
                + "u UU N... 100644 100644 100644 100644 a b c conflict\0? new\0")
        XCTAssertEqual(checkout.changes, 3)
        XCTAssertEqual(checkout.conflicts, 1)
        XCTAssertEqual(checkout.ahead, 17)
        XCTAssertEqual(checkout.behind, 8)
    }

    func testPatchPreviewDetectsOneExtraLineWithoutLosingBlankLines() {
        let text = String(repeating: "+a\r\n", count: 1500)
        XCTAssertFalse(PatchRows(text: text, split: false, expanded: false).truncated)
        XCTAssertTrue(PatchRows(text: text + "\n", split: true, expanded: false).truncated)
        XCTAssertEqual(PartialPatch(text + "\nmore", lineLimit: 1501).lines.last, "")
        XCTAssertEqual(PartialPatch(text + "\nmore").lines.count, 1502)
    }

    func testTrackedDiffPreviewRetainsFullContentOnlyOnRequest() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try await repo.seed("base\n")
        try repo.write(String(repeating: "x", count: 1_100_000) + "end\n")
        let snapshot = try await repo.snapshot()
        let file = try XCTUnwrap(snapshot.changes.files.first)
        let preview = try await file.preview(at: repo.path, allowLarge: false)
        XCTAssertEqual(preview, .tooLarge)
        guard case .text(let full) = try await file.preview(at: repo.path, allowLarge: true) else {
            return XCTFail("Expected the full diff")
        }
        XCTAssertTrue(full.hasSuffix("end\n"))
    }

    func testSplitDiffMatchesLineNumbersAcrossHunks() {
        let patch = "@@ -5,2 +5,3 @@\n-old\n+new\n+more\n next\n@@ -20 +21 @@\n-last\n+changed\n"
        let rows = PatchRows(text: patch, split: true, expanded: false)
        XCTAssertEqual(rows.rows.count, 6)
        XCTAssertEqual(rows.rows[1].left?.comparison, "new")
        XCTAssertNil(rows.rows[2].left)
        XCTAssertEqual(rows.rows[3].right?.newNumber, 7)
        XCTAssertEqual(rows.rows.last?.left?.oldNumber, 20)
        XCTAssertEqual(rows.rows.last?.right?.newNumber, 21)
        XCTAssertEqual(rows.additions, 3)
        XCTAssertEqual(rows.deletions, 2)
    }

    func testUnbornWorktreeUsesLiteralPathsAndLeavesWorktreeIntact() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        let name = ":(glob)*\t\n.txt"
        try repo.write("literal", name: name)
        try repo.write("other", name: "another.txt")
        let initial = try await repo.snapshot()
        let target = try XCTUnwrap(initial.changes.files.first { $0.path == name })
        _ = try await initial.toggle([target])
        let next = try await repo.snapshot()
        XCTAssertEqual(next.changes.group(.staged).map(\.path), [name])
        _ = try await next.toggle(next.changes.group(.staged))
        let final = try await repo.snapshot()
        XCTAssertEqual(final.changes.group(.untracked).count, 2)
        XCTAssertEqual(try target.workingContent(at: repo.path), .text("literal"))
    }

    func testLineStagingAndUnstagingRoundTripCRLF() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        let name = "strange \nfile"
        try await repo.seed("header\r\nold\r\nend\r\n", name: name)
        try repo.write("header\r\nnew\r\nend\r\n", name: name)
        let snapshot = try await repo.snapshot()
        let file = try XCTUnwrap(snapshot.changes.group(.unstaged).first)
        let diff = try await file.diff(at: repo.path)
        let lines = PartialPatch(diff).lines
        let hunk = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("@@ ") })
        let line = try XCTUnwrap(lines.firstIndex(of: "+new\r"))
        _ = try await snapshot.apply(file, text: diff, hunk: hunk, line: line)
        let partial = try await repo.git("show", ":\(name)")
        XCTAssertEqual(partial, "header\r\nold\r\nnew\r\nend\r\n")
        let updated = try await repo.snapshot()
        let staged = try XCTUnwrap(updated.changes.group(.staged).first)
        let reverse = try await staged.diff(at: repo.path)
        let changes = PartialPatch(reverse).lines
        let reverseHunk = try XCTUnwrap(changes.firstIndex { $0.hasPrefix("@@ ") })
        let reverseLine = try XCTUnwrap(changes.firstIndex(of: "+new\r"))
        _ = try await updated.apply(staged, text: reverse, hunk: reverseHunk, line: reverseLine)
        let original = try await repo.git("show", ":\(name)")
        XCTAssertEqual(original, "header\r\nold\r\nend\r\n")
    }

    func testSecondHunkAndCommitLeaveUnrelatedChangesUntouched() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        let gap = (1...20).map(String.init).joined(separator: "\n")
        try await repo.seed("first\n\(gap)\nlast")
        try repo.write("insert\nfirst\n\(gap)\nchanged")
        let snapshot = try await repo.snapshot()
        let file = try XCTUnwrap(snapshot.changes.group(.unstaged).first)
        let text = try await file.diff(at: repo.path)
        let hunk = try XCTUnwrap(PartialPatch(text).lines.lastIndex { $0.hasPrefix("@@ ") })
        _ = try await snapshot.apply(file, text: text, hunk: hunk, line: nil)
        let updated = try await repo.snapshot()
        _ = try await updated.commit(message: "Only the bottom edit", amend: false, sign: false)
        let committed = try await repo.git("show", "HEAD:file")
        XCTAssertEqual(committed, "first\n\(gap)\nchanged")
        let amended = try await repo.snapshot()
        XCTAssertEqual(amended.changes.group(.unstaged).map(\.path), ["file"])
        _ = try await amended.commit(message: "Reword", amend: true, sign: false)
        let saved = try await repo.git("for-each-ref", "--format=%(objectname)", "refs/branchy/recovery/")
        XCTAssertEqual(saved.trimmingCharacters(in: .newlines), amended.changes.head)
    }

    func testDiscardRejectsExternalEditAndPreservesStagedChanges() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try await repo.seed("first")
        try repo.write("staged")
        try await repo.git("add", "--", "file")
        try repo.write("second")
        let snapshot = try await repo.snapshot()
        let file = try XCTUnwrap(snapshot.changes.group(.unstaged).first)
        try repo.write("external edit")
        do {
            _ = try await snapshot.discard(file)
            XCTFail("A stale discard should have failed")
        } catch ChangeFailure.stale {}
        XCTAssertEqual(try file.workingContent(at: repo.path), .text("external edit"))
        let updated = try await repo.snapshot()
        _ = try await updated.discard(file)
        XCTAssertEqual(try file.workingContent(at: repo.path), .text("staged"))
        let final = try await repo.snapshot()
        XCTAssertEqual(final.changes.group(.staged).map(\.path), ["file"])
    }

    func testConflictEditorChecksMarkersAndContinuesMerge() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        let snapshot = try await repo.conflict()
        XCTAssertEqual(snapshot.operation, .merge)
        let file = try XCTUnwrap(snapshot.changes.group(.conflicts).first)
        let base = try await file.sideContent(1, at: repo.path)
        XCTAssertEqual(base, .text("base\n"))
        do {
            _ = try await snapshot.resolve(file, with: .workingFile)
            XCTFail("Unresolved markers should block staging")
        } catch ChangeFailure.conflictMarkers {}
        guard case .text(let original) = try file.workingContent(at: repo.path) else { return XCTFail("Expected text") }
        _ = try await snapshot.resolve(file, with: .edited(original: original, result: "merged\n"))
        let resolved = try await repo.snapshot()
        XCTAssertTrue(resolved.changes.group(.conflicts).isEmpty)
        _ = try await resolved.perform(.proceed)
        let result = try await repo.git("show", "HEAD:file")
        XCTAssertEqual(result, "merged\n")
    }

    func testDeleteSideAndAbortMerge() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        let snapshot = try await repo.conflict(delete: true)
        let file = try XCTUnwrap(snapshot.changes.group(.conflicts).first)
        let ours = try await file.sideContent(2, at: repo.path)
        XCTAssertEqual(ours, .missing)
        _ = try await snapshot.resolve(file, with: .side(2))
        XCTAssertEqual(try file.workingContent(at: repo.path), .missing)
        let resolved = try await repo.snapshot()
        _ = try await resolved.perform(.abort)
        let aborted = try await repo.snapshot()
        XCTAssertNil(aborted.operation)
    }
}

extension ChangesTests {
    func testInteractiveRebaseCanAmendCleanEditStopAndContinue() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try await repo.seed("one\n")
        try repo.write("two\n")
        try await repo.git("commit", "-am", "Second")
        _ = try await Git.run(
            ["rebase", "-i", "HEAD~1"], at: repo.path,
            environment: ["GIT_SEQUENCE_EDITOR": "/usr/bin/sed -i '' 's/^pick /edit /'"])
        let paused = try await repo.snapshot()
        XCTAssertEqual(paused.operation, .rebase)
        XCTAssertEqual(paused.pending?.editingCommit, true)
        XCTAssertTrue(paused.changes.files.isEmpty)
        _ = try await paused.commit(message: "Edited message", amend: true, sign: false)
        let updated = try await repo.snapshot()
        _ = try await updated.perform(.proceed)
        let final = try await repo.snapshot()
        XCTAssertNil(final.operation)
        XCTAssertEqual(final.changes.branch, "main")
        let latest = try await repo.git("log", "-1", "--format=%s")
        XCTAssertEqual(latest, "Edited message\n")
    }

    func testPausedRebaseRefusesEditSkipAndNewIgnoredCollision() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try await repo.seed("original\n")
        try repo.write(".env\n", name: ".gitignore")
        try await repo.git("add", ".gitignore")
        try await repo.git("commit", "-m", "Ignore private files")
        try repo.write("upstream", name: ".env")
        try await repo.git("add", "-f", ".env")
        try await repo.git("commit", "-m", "Add environment")
        _ = try await Git.run(
            ["rebase", "-i", "HEAD~2"], at: repo.path,
            environment: ["GIT_SEQUENCE_EDITOR": "/usr/bin/sed -i '' '1s/^pick /edit /'"])
        try repo.write("unstaged edits")
        let editing = try await repo.snapshot()
        XCTAssertTrue(editing.editingCommit)
        XCTAssertEqual(editing.pending?.allowsSkip, false)
        do {
            _ = try await editing.perform(.skip)
            XCTFail("Skipping an edit stop discards tracked edits.")
        } catch ChangeFailure.stale {}
        XCTAssertEqual(try String(contentsOfFile: repo.path + "/file", encoding: .utf8), "unstaged edits")
        try await repo.git("restore", "file")
        try repo.write("local", name: ".env")
        for step in [OperationStep.proceed, .abort] {
            do {
                _ = try await repo.snapshot().perform(step)
                XCTFail("Ignored file would be overwritten.")
            } catch { XCTAssertTrue(error.localizedDescription.contains("ignored file")) }
            XCTAssertEqual(try String(contentsOfFile: repo.path + "/.env", encoding: .utf8), "local")
        }
        try FileManager.default.removeItem(at: repo.root.appendingPathComponent(".env"))
        _ = try await repo.snapshot().perform(.proceed)
        let final = try await repo.snapshot()
        XCTAssertNil(final.operation)
    }

    func testStaleIndexBlocksCommitAndStalePatchIsRejected() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try await repo.seed("one\n")
        try repo.write("first\n")
        let before = try await repo.snapshot()
        let file = try XCTUnwrap(before.changes.group(.unstaged).first)
        let old = try await file.diff(at: repo.path)
        let hunk = try XCTUnwrap(PartialPatch(old).lines.firstIndex { $0.hasPrefix("@@ ") })
        try repo.write("changed\n")
        let changed = try await repo.snapshot()
        do {
            _ = try await changed.apply(file, text: old, hunk: hunk, line: nil)
            XCTFail("Patch no longer matches the file")
        } catch ChangeFailure.stale {}
        _ = try await changed.toggle([file])
        let staged = try await repo.snapshot()
        try repo.write("staged elsewhere\n")
        try await repo.git("add", "--", "file")
        do {
            _ = try await staged.commit(message: "Unexpected", amend: false, sign: false)
            XCTFail("Commit should stop if the index changed")
        } catch ChangeFailure.stale {}
        let committed = try await repo.git("show", "HEAD:file")
        XCTAssertEqual(committed, "one\n")
    }

    func testBinaryAndOversizedUntrackedPreviews() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try repo.write("abc\0def", name: "binary")
        try repo.write(String(repeating: "a", count: 1_048_577), name: "large")
        let snapshot = try await repo.snapshot()
        let binary = try XCTUnwrap(snapshot.changes.files.first { $0.path == "binary" })
        XCTAssertEqual(try binary.workingContent(at: repo.path), .binary)
        let large = try XCTUnwrap(snapshot.changes.files.first { $0.path == "large" })
        XCTAssertEqual(try large.workingContent(at: repo.path), .tooLarge)
        guard case .text(let all) = try large.workingContent(at: repo.path, allowLarge: true) else {
            return XCTFail("Expected a full preview when explicitly requested")
        }
        XCTAssertEqual(all.utf8.count, 1_048_577)
    }
}

extension ChangesTests {
    func testUntrackedLineUsesPrivateIndexAndPreservesNewFileMode() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try await repo.seed("existing\n")
        let name = "new \nname"
        try repo.write("line 1\nline 2\nline 3", name: name)
        let initial = try await repo.snapshot()
        let new = try XCTUnwrap(initial.changes.group(.untracked).first)
        guard case .text(let text) = try await new.preview(at: repo.path, allowLarge: true) else {
            return XCTFail("Expected new file preview")
        }
        _ = try await initial.apply(new, text: text, hunk: 0, line: 2)
        let selected = try await repo.git("show", ":\(name)")
        XCTAssertEqual(selected, "line 2\n")
        let partial = try await repo.snapshot()
        _ = try await partial.toggle(partial.changes.group(.unstaged))
        let staged = try await repo.snapshot()
        let addition = try XCTUnwrap(staged.changes.group(.staged).first)
        let diff = try await addition.diff(at: repo.path)
        let lines = PartialPatch(diff).lines
        let header = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("@@ ") })
        let line = try XCTUnwrap(lines.firstIndex(of: "+line 2"))
        _ = try await staged.apply(addition, text: diff, hunk: header, line: line)
        let remaining = try await repo.git("show", ":\(name)")
        XCTAssertEqual(remaining, "line 1\nline 3")
        XCTAssertEqual(try addition.workingContent(at: repo.path), .text("line 1\nline 2\nline 3"))
    }

    func testPartialDeletionBothDirections() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try await repo.seed("a\nb\nc\n")
        try FileManager.default.removeItem(at: repo.root.appendingPathComponent("file"))
        let snapshot = try await repo.snapshot()
        let deleted = try XCTUnwrap(snapshot.changes.group(.unstaged).first)
        let diff = try await deleted.diff(at: repo.path)
        let lines = PartialPatch(diff).lines
        let hunk = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("@@ ") })
        let line = try XCTUnwrap(lines.firstIndex(of: "-b"))
        _ = try await snapshot.apply(deleted, text: diff, hunk: hunk, line: line)
        let selected = try await repo.git("show", ":file")
        XCTAssertEqual(selected, "a\nc\n")
        let partial = try await repo.snapshot()
        _ = try await partial.toggle(partial.changes.group(.unstaged))
        let staged = try await repo.snapshot()
        let deletion = try XCTUnwrap(staged.changes.group(.staged).first)
        let reverse = try await deletion.diff(at: repo.path)
        let reversed = PartialPatch(reverse).lines
        let reverseHunk = try XCTUnwrap(reversed.firstIndex { $0.hasPrefix("@@ ") })
        let reverseLine = try XCTUnwrap(reversed.firstIndex(of: "-b"))
        _ = try await staged.apply(deletion, text: reverse, hunk: reverseHunk, line: reverseLine)
        let remaining = try await repo.git("show", ":file")
        XCTAssertEqual(remaining, "b\n")
        XCTAssertEqual(try deletion.workingContent(at: repo.path), .missing)
    }
}

extension ChangesTests {
    private func assertPathBlocked(_ action: () async throws -> String, line: UInt = #line) async throws {
        do {
            _ = try await action()
            XCTFail("A file path must not select another entry", line: line)
        } catch ChangeFailure.overlap {}
    }

    func testDirectoryReplacingTrackedFileProtectsIgnoredAndUntrackedChildren() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try repo.write(".env\n", name: ".gitignore")
        try await repo.seed("tracked\n")
        let path = repo.root.appendingPathComponent("file")
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        try repo.write("keep me", name: "file/untracked")
        try repo.write("keep me too", name: "file/.env")
        let snapshot = try await repo.snapshot()
        let deleted = try XCTUnwrap(snapshot.changes.group(.unstaged).first)
        let child = try XCTUnwrap(snapshot.changes.group(.untracked).first)
        XCTAssertEqual(deleted.path, "file")
        XCTAssertEqual(child.path, "file/untracked")
        try await assertPathBlocked { try await snapshot.discard(deleted) }
        try await assertPathBlocked { try await snapshot.toggle([deleted]) }
        try await assertPathBlocked { try await snapshot.toggle([child]) }
        XCTAssertEqual(try String(contentsOf: path.appendingPathComponent("untracked"), encoding: .utf8), "keep me")
        XCTAssertEqual(try String(contentsOf: path.appendingPathComponent(".env"), encoding: .utf8), "keep me too")
        let index = try await repo.git("diff", "--cached", "--name-only")
        XCTAssertEqual(index, "")
    }

    func testDirectoryToFileRejectsIndexAndHeadDescendantsEvenIfLeafMissing() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        let folder = repo.root.appendingPathComponent("dir")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try await repo.seed("tracked\n", name: "dir/child")
        try FileManager.default.removeItem(at: folder)
        try repo.write("replacement\n", name: "dir")
        let before = try await repo.snapshot()
        let replacement = try XCTUnwrap(before.changes.group(.untracked).first)
        let old = try XCTUnwrap(before.changes.group(.unstaged).first)
        try await assertPathBlocked { try await before.toggle([replacement]) }
        try await assertPathBlocked { try await before.discard(old) }
        try await repo.git("add", "-A")
        try FileManager.default.removeItem(at: folder)
        let after = try await repo.snapshot()
        let inserted = try XCTUnwrap(after.changes.group(.staged).first { $0.path == "dir" })
        let index = try await repo.git("ls-files", "-s", "-z")
        try await assertPathBlocked { try await after.toggle([inserted]) }
        let final = try await repo.git("ls-files", "-s", "-z")
        XCTAssertEqual(index, final)
    }

    func testRestoreRejectsSymlinkAncestorInsideWorktree() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        let dir = repo.root.appendingPathComponent("dir")
        let sibling = repo.root.appendingPathComponent("sibling")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        try await repo.seed("tracked", name: "dir/child")
        try FileManager.default.moveItem(at: dir, to: sibling)
        try repo.write("other", name: "sibling/child")
        try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: sibling)
        let snapshot = try await repo.snapshot()
        let deletion = try XCTUnwrap(snapshot.changes.group(.unstaged).first { $0.path == "dir/child" })
        try await assertPathBlocked { try await snapshot.discard(deletion) }
        let saved = try String(contentsOf: sibling.appendingPathComponent("child"), encoding: .utf8)
        XCTAssertEqual(saved, "other")
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: dir.path), sibling.path)
    }

    private func rebaseEdit(_ repo: ChangesFixture, conflicting: Bool) async throws -> String {
        try await repo.seed("base\n")
        try await repo.git("switch", "-c", "topic")
        try repo.write("topic\n")
        try await repo.git("commit", "-am", "Topic")
        try await repo.git("switch", "main")
        try repo.write("upstream\n", name: conflicting ? "file" : "other")
        try await repo.git("add", "-A")
        try await repo.git("commit", "-m", "Upstream")
        let base = try await repo.git("rev-parse", "HEAD").trimmingCharacters(in: .newlines)
        try await repo.git("switch", "topic")
        do {
            _ = try await Git.run(
                ["rebase", "-i", "main"], at: repo.path,
                environment: ["GIT_SEQUENCE_EDITOR": "/usr/bin/sed -i '' 's/^pick /edit /'"])
            if conflicting { XCTFail("Expected a rebase conflict") }
        } catch {
            if !conflicting { throw error }
        }
        return base
    }

    func testFailedEditCannotAmendBaseEvenAfterResolutionIsStaged() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        let base = try await rebaseEdit(repo, conflicting: true)
        let conflict = try await repo.snapshot()
        XCTAssertEqual(conflict.operation, .rebase)
        XCTAssertFalse(conflict.editingCommit)
        let file = try XCTUnwrap(conflict.changes.group(.conflicts).first)
        _ = try await conflict.resolve(file, with: .side(3))
        let resolved = try await repo.snapshot()
        XCTAssertFalse(resolved.editingCommit)
        XCTAssertEqual(resolved.changes.head, base)
        do {
            _ = try await resolved.commit(message: "Wrong target", amend: true, sign: false)
            XCTFail("Resolving the conflict must not enable amending the previous commit")
        } catch ChangeFailure.stale {}
        let stillBase = try await repo.git("rev-parse", "HEAD").trimmingCharacters(in: .newlines)
        XCTAssertEqual(stillBase, base)
    }

    func testSkipProtectsUnrelatedTrackedEditsAndAllowsDiscardingResolution() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try repo.write("original\n", name: "unrelated")
        let base = try await rebaseEdit(repo, conflicting: true)
        try repo.write("precious\n", name: "unrelated")
        for group in [ChangeGroup.unstaged, .staged] {
            if group == .staged { try await repo.git("add", "unrelated") }
            let paused = try await repo.snapshot()
            XCTAssertEqual(paused.changes.group(group).map(\.path), ["unrelated"])
            do {
                _ = try await paused.perform(.skip)
                XCTFail("Skip would discard \(group.rawValue) edits")
            } catch { XCTAssertTrue(error.localizedDescription.contains("unrelated"), error.localizedDescription) }
            XCTAssertEqual(try String(contentsOfFile: repo.path + "/unrelated", encoding: .utf8), "precious\n")
        }
        try await repo.git("restore", "--source=HEAD", "--staged", "--worktree", "--", "unrelated")
        let conflict = try await repo.snapshot()
        let file = try XCTUnwrap(conflict.changes.group(.conflicts).first)
        _ = try await conflict.resolve(file, with: .side(3))
        let resolved = try await repo.snapshot()
        XCTAssertEqual(resolved.changes.group(.staged).map(\.path), ["file"])
        _ = try await resolved.perform(.skip)
        let final = try await repo.snapshot()
        XCTAssertNil(final.operation)
        XCTAssertEqual(final.changes.head, base)
    }

    func testPendingStepsRefuseEditsHiddenFromStatus() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try repo.write("original\n", name: "unrelated")
        _ = try await rebaseEdit(repo, conflicting: true)
        let paused = try await repo.snapshot()
        try await repo.git("update-index", "--assume-unchanged", "unrelated")
        try repo.write("precious\n", name: "unrelated")
        for step in [OperationStep.skip, .abort, .proceed] {
            do {
                _ = try await paused.perform(step)
                XCTFail("A hidden edit must block \(step.rawValue)")
            } catch { XCTAssertTrue(error.localizedDescription.contains("unrelated"), error.localizedDescription) }
            XCTAssertEqual(try String(contentsOfFile: repo.path + "/unrelated", encoding: .utf8), "precious\n")
        }
    }

    func testDestructiveRebaseStepsRecheckConflictFilesAndPlan() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        func assertRefused(_ snapshot: ChangesSnapshot) async throws {
            for step in [OperationStep.skip, .abort] {
                do {
                    _ = try await snapshot.perform(step)
                    XCTFail("A stale \(step.rawValue) must stop")
                } catch ChangeFailure.stale {}
            }
        }
        _ = try await rebaseEdit(repo, conflicting: true)
        let beforeEdit = try await repo.snapshot()
        try repo.write("edited outside Branchy\n")
        try await assertRefused(beforeEdit)
        let beforePlanChange = try await repo.snapshot()
        try repo.write("break\n", name: ".git/rebase-merge/git-rebase-todo")
        try await assertRefused(beforePlanChange)
        XCTAssertEqual(try String(contentsOfFile: repo.path + "/file", encoding: .utf8), "edited outside Branchy\n")
    }

    func testConsecutiveEditStopsHaveDistinctAmendTargets() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        try await repo.seed("base\n")
        for message in ["First", "Second"] {
            try repo.write(message)
            try await repo.git("commit", "-am", message)
        }
        _ = try await Git.run(
            ["rebase", "-i", "HEAD~2"], at: repo.path,
            environment: ["GIT_SEQUENCE_EDITOR": "/usr/bin/sed -i '' 's/^pick /edit /'"])
        let first = try await repo.snapshot()
        let target = try XCTUnwrap(first.pending?.amendHead)
        let refreshed = try await repo.snapshot()
        XCTAssertEqual(refreshed.pending?.amendHead, target)
        _ = try await refreshed.perform(.proceed)
        let second = try await repo.snapshot()
        let secondTarget = try XCTUnwrap(second.pending?.amendHead)
        XCTAssertNotEqual(secondTarget, target)
        let metadata = await CommitMetadata.read(for: second)
        XCTAssertEqual(metadata.head, secondTarget)
        XCTAssertEqual(metadata.message, "Second")
    }

    func testEditMarkerMatchesReplayedCommitAndExpiresAfterExternalAmend() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        _ = try await rebaseEdit(repo, conflicting: false)
        let paused = try await repo.snapshot()
        XCTAssertTrue(paused.editingCommit)
        XCTAssertNotEqual(paused.pending?.target, paused.changes.head)
        XCTAssertEqual(paused.pending?.amendHead, paused.changes.head)
        try await repo.git("commit", "--amend", "-m", "New HEAD")
        let changed = try await repo.snapshot()
        XCTAssertFalse(changed.editingCommit)
        do {
            _ = try await paused.commit(message: "Stale", amend: true, sign: false)
            XCTFail("The old edit stop must not authorize a new HEAD")
        } catch ChangeFailure.stale {}
    }

    func testRefreshBindsMetadataAndSidesToAcceptedSnapshot() async throws {
        let repo = try await ChangesFixture()
        defer { repo.remove() }
        let first = try await repo.conflict()
        let file = try XCTUnwrap(first.changes.group(.conflicts).first)
        let preview = try await ConflictPreview.read(file: file, snapshot: first)
        XCTAssertTrue(preview.matches(file, snapshot: first))
        XCTAssertEqual(preview.sides[1], .text("current\n"))
        XCTAssertEqual(preview.sides[2], .text("topic\n"))
        var different = file
        different.blobs.swapAt(1, 2)
        XCTAssertFalse(preview.matches(different, snapshot: first))
        let refresh = try await repo.snapshot()
        XCTAssertFalse(preview.matches(file, snapshot: refresh))
        XCTAssertEqual(preview.identity, ConflictIdentity(file: file, snapshot: refresh))
        _ = try await refresh.perform(.abort)
        let old = try await repo.snapshot()
        try await repo.git("commit", "--amend", "-m", "Updated subject")
        let accepted = try await repo.snapshot()
        let late = await CommitMetadata.read(for: old)
        XCTAssertEqual(late.message, "Main")
        XCTAssertTrue(late.matches(old))
        XCTAssertFalse(late.matches(accepted))
        let current = await CommitMetadata.read(for: accepted)
        XCTAssertTrue(current.matches(accepted))
        XCTAssertEqual(current.message, "Updated subject")
    }
}
