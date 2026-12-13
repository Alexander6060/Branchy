import Foundation

enum OperationStep: String {
    case proceed = "continue"
    case skip, abort
}

enum Resolution {
    case side(Int)
    case edited(original: String, result: String)
    case workingFile
}

extension ChangesSnapshot {
    func toggle(_ files: [WorktreeChange]) async throws -> String {
        guard let first = files.first, first.group != .conflicts,
            files.allSatisfy({ $0.group == first.group && changes.file($0.id) == $0 })
        else {
            throw ChangeFailure.stale
        }
        let undo = first.group == .staged
        let args = ["--literal-pathspecs", undo ? "reset" : "add", "--pathspec-from-file=-", "--pathspec-file-nul"]
        let names = files.flatMap(\.paths).joined(separator: "\0") + "\0"
        return try await Git.withWriteLock(at: path, expectedBranch: changes.branch) {
            try await verifyFileSelection(files)
            _ = try await Git.run(args, at: path, input: Data(names.utf8))
            return "\(undo ? "Unstaged" : "Staged") \(files.count) \(files.count == 1 ? "file" : "files")."
        }
    }

    func apply(_ file: WorktreeChange, text: String, hunk: Int, line: Int?) async throws -> String {
        let reverse = file.group == .staged
        guard file.canSplit, changes.file(file.id) == file, !text.contains("\u{fffd}") else {
            throw ChangeFailure.unsupportedPatch
        }
        let args = ["apply", "--cached", "--whitespace=nowarn"] + (reverse ? ["--reverse"] : [])
        return try await Git.withWriteLock(at: path, expectedBranch: changes.branch) {
            try await verifyFileSelection([file])
            guard case .text(let fresh) = try await file.preview(at: path, allowLarge: true),
                fresh.utf8.elementsEqual(text.utf8)
            else { throw ChangeFailure.stale }
            let patch: Data
            if file.group == .untracked {
                patch = try await file.newFilePatch(at: path, text: text, hunk: hunk, line: line)
            } else {
                patch = try PartialPatch(text).data(hunk: hunk, line: line, reverse: reverse)
            }
            _ = try await Git.run(args + ["--check"], at: path, input: patch)
            _ = try await Git.run(args, at: path, input: patch)
            return "\(reverse ? "Unstaged" : "Staged") one \(line == nil ? "hunk" : "line")."
        }
    }

    func discard(_ file: WorktreeChange) async throws -> String {
        guard file.canDiscard, changes.file(file.id) == file else { throw ChangeFailure.unsupportedFile }
        return try await Git.withWriteLock(at: path, expectedBranch: changes.branch) {
            try await verifyFileSelection([file])
            _ = try await Git.run(["--literal-pathspecs", "restore", "--worktree", "--", file.path], at: path)
            return "Restored \(file.path) from the index."
        }
    }

    func commit(message: String, amend: Bool, sign: Bool) async throws -> String {
        guard !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            operation == nil || (amend && editingCommit),
            changes.group(.conflicts).isEmpty, amend || !changes.group(.staged).isEmpty
        else {
            throw ChangeFailure.stale
        }
        return try await Git.withWriteLock(at: path, expectedBranch: changes.branch) {
            try await verify()
            if amend {
                guard let head = changes.head else { throw ChangeFailure.stale }
                try await Git.saveRecovery(head, at: path)
            }
            let args = ["commit", "-F", "-"] + (amend ? ["--amend"] : []) + (sign ? ["--gpg-sign"] : [])
            _ = try await Git.run(args, at: path, input: Data(message.utf8))
            let hash = (try? await Git.line(["rev-parse", "--short", "HEAD"], at: path)) ?? "HEAD"
            var signing = "signature unknown"
            if let commit = try? await Git.run(["cat-file", "commit", "HEAD"], at: path) {
                let header = commit.components(separatedBy: "\n\n").first ?? ""
                signing = header.contains("\ngpgsig ") || header.contains("\ngpgsig-sha256 ") ? "signed" : "unsigned"
            }
            return "\(amend ? "Amended" : "Committed") \(hash) · \(signing)"
        }
    }

    func perform(_ step: OperationStep) async throws -> String {
        guard let pending, pending.allowsSkip || step != .skip else { throw ChangeFailure.stale }
        let operation = pending.operation
        return try await Git.withWriteLock(at: path, expectedBranch: changes.branch) {
            try await Git.protectSkippedFiles(at: path)
            if step == .skip { try await protectSkip(pending) }
            if operation == .rebase {
                // Files can appear while Git is paused, even at a clean edit stop.
                guard
                    [pending.originalHead, pending.onto].allSatisfy({
                        [40, 64].contains($0.count) && $0.allSatisfy(\.isHexDigit)
                    })
                else { throw BranchyError("Cannot verify the rebase range. Check its state in Terminal.") }
                let changes =
                    step == .abort
                    ? ["diff", "--name-only", "--no-renames", "-z", "HEAD", pending.originalHead, "--"]
                    : Git.pathsInHistory(pending.onto + ".." + pending.originalHead)
                try await Git.protectIgnored(at: path, changes: changes)
            }
            // A rebase range can take time to inspect. Recheck the reviewed
            // files and the sequencer plan immediately before executing.
            try await verify(files: changes.files)
            let result = try await Git.run([operation.rawValue, "--" + step.rawValue], at: path)
            return result.split(separator: "\n").last.map(String.init) ?? "\(operation.title) updated."
        }
    }

    // Git can reset the whole index and working tree on skip. Conflicted
    // files have their own group. Cleanly applied parts are already staged.
    private func protectSkip(_ pending: PendingOperation.State) async throws {
        if let edit = changes.files.first(where: { $0.group == .unstaged }) {
            throw BranchyError("Skipping could discard unstaged edits in \(edit.path). Save them before skipping.")
        }
        let staged = changes.group(.staged)
        guard !staged.isEmpty, pending.operation == .rebase else { return }
        guard [40, 64].contains(pending.target.count), pending.target.allSatisfy(\.isHexDigit) else {
            throw BranchyError(
                "Cannot identify the current commit. Review the staged files in Terminal before skipping.")
        }
        let files = try await Command.run("git", Git.pathsInHistory(pending.target + "^!"), at: path)
        let affected = Set(files.split(separator: 0))
        for path in staged.flatMap(\.paths) where !affected.contains(Data(path.utf8)) {
            throw BranchyError("Skipping could discard staged edits in \(path) outside this commit. Save them first.")
        }
    }

    func resolve(_ file: WorktreeChange, with choice: Resolution) async throws -> String {
        guard changes.file(file.id) == file, file.group == .conflicts, !file.submodule else {
            throw ChangeFailure.unsupportedFile
        }
        return try await Git.withWriteLock(at: path, expectedBranch: changes.branch) {
            try await verifyFileSelection([file])
            switch choice {
            case .side(let stage):
                guard (2...3).contains(stage), file.blobs.count == 3 else { throw ChangeFailure.stale }
                if file.blobs[stage - 1].allSatisfy({ $0 == "0" }) {
                    _ = try await Git.run(["--literal-pathspecs", "rm", "--", file.path], at: path)
                    return "Resolved \(file.path) as deleted."
                }
                let side = stage == 2 ? "--ours" : "--theirs"
                _ = try await Git.run(["--literal-pathspecs", "checkout", side, "--", file.path], at: path)
            case .edited(let original, let result):
                guard case .text(let current) = try file.workingContent(at: path),
                    current.utf8.elementsEqual(original.utf8)
                else { throw ChangeFailure.stale }
                try Self.checkMarkers(result)
                let url = try file.localURL(at: path)
                try Data(result.utf8).write(to: url, options: .atomic)
            case .workingFile:
                if case .text(let text) = try file.workingContent(at: path) { try Self.checkMarkers(text) }
            }
            _ = try await Git.run(["--literal-pathspecs", "add", "--", file.path], at: path)
            return "Resolved and staged \(file.path)."
        }
    }

    static func hasMarkers(_ result: String) -> Bool {
        result.split(whereSeparator: \.isNewline).contains { $0.hasPrefix("<<<<<<<") || $0.hasPrefix(">>>>>>>") }
    }

    private static func checkMarkers(_ result: String) throws {
        if hasMarkers(result) { throw ChangeFailure.conflictMarkers }
    }
}

enum ChangeContent: Equatable {
    case missing, binary, tooLarge, external
    case text(String)

    static func decode(_ data: Data) -> Self {
        guard !data.contains(0), let text = String(data: data, encoding: .utf8) else { return .binary }
        return .text(text)
    }

    var explanation: String {
        switch self {
        case .text: return ""
        case .missing: return "File absent on this side."
        case .binary: return "Binary or non-UTF-8 file."
        case .tooLarge: return "This file exceeds the 1 MB preview limit."
        case .external: return "Open this file in an external editor."
        }
    }
}

extension WorktreeChange {
    var canSplit: Bool { group != .conflicts && ["M", "A", "D", "?"].contains(code) && !submodule }
    var canDiscard: Bool { group == .unstaged && ["M", "D", "T"].contains(code) && !submodule }

    func localURL(at root: String) throws -> URL {
        let checkout = URL(fileURLWithPath: root, isDirectory: true).resolvingSymlinksInPath()
        let url = checkout.appendingPathComponent(path)
        // Never follow a directory link outside this checkout when inspecting or saving a resolution.
        let parent = url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        guard parent.path == checkout.path || parent.path.hasPrefix(checkout.path + "/") else {
            throw ChangeFailure.unsupportedPath
        }
        return url
    }

    func workingContent(at root: String, allowLarge: Bool = false) throws -> ChangeContent {
        let url = try localURL(at: root)
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            if errno == ENOENT { return .missing }
            throw ChangeFailure.unsupportedFile
        }
        guard (info.st_mode & S_IFMT) == S_IFREG else { return .external }
        guard allowLarge || info.st_size < 1_048_576 else { return .tooLarge }
        return .decode(try Data(contentsOf: url))
    }

    func diff(at root: String, environment: [String: String] = [:], output: Command.Output = .memory) async throws
        -> String
    {
        let options = [
            "--literal-pathspecs", "-c", "diff.suppressBlankEmpty=false", "diff", "--no-color",
            "--no-ext-diff", "--no-textconv", "--src-prefix=a/", "--dst-prefix=b/", "--unified=3",
        ]
        let cached = group == .staged ? ["--cached"] : []
        return try await Git.run(options + cached + ["--"] + paths, at: root, environment: environment, output: output)
    }

    // Let Git handle path quoting, executable bits, and clean filters. An intent-to-add
    // entry in a disposable index keeps the real index untouched until apply succeeds.
    fileprivate func newFilePatch(at root: String, text: String, hunk: Int, line: Int?) async throws -> Data {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let env = ["GIT_INDEX_FILE": directory.appendingPathComponent("index").path]
        _ = try await Git.run(["--literal-pathspecs", "add", "-N", "--", path], at: root, environment: env)
        let patch = try await PartialPatch(diff(at: root, environment: env))
        guard let start = patch.lines.firstIndex(where: { $0.hasPrefix("@@ ") }), hunk == 0 else {
            throw ChangeFailure.unsupportedPatch
        }
        let actual = patch.lines.dropFirst(start + 1).filter { $0.hasPrefix("+") }
        let shown = PartialPatch(text).lines.dropFirst()
        guard actual.elementsEqual(shown, by: { $0.utf8.elementsEqual($1.utf8) }) else {
            throw ChangeFailure.unsupportedPatch
        }
        return try patch.data(hunk: start, line: line.map { start + $0 }, reverse: false)
    }

    func preview(at root: String, allowLarge: Bool) async throws -> ChangeContent {
        if group == .untracked {
            let content = try workingContent(at: root, allowLarge: allowLarge)
            guard case .text(let new) = content else { return content }
            guard !new.isEmpty else { return .text("Empty file") }
            let lines = PartialPatch(new).lines
            let header = "@@ -0,0 +1,\(lines.count) @@\n"
            return .text(header + lines.map { "+" + $0 }.joined(separator: "\n") + "\n")
        }
        let limit = 1_048_576
        let result = try await diff(at: root, output: allowLarge ? .memory : .prefix(limit + 1))
        if !allowLarge && result.utf8.count > limit { return .tooLarge }
        if result.contains("\nBinary files ") || result.contains("\u{fffd}") { return .binary }
        return .text(result)
    }

    func sideContent(_ stage: Int, at root: String) async throws -> ChangeContent {
        guard blobs.indices.contains(stage - 1) else { throw ChangeFailure.stale }
        let blob = blobs[stage - 1]
        guard !blob.allSatisfy({ $0 == "0" }) else { return .missing }
        let size = try await Git.line(["cat-file", "-s", blob], at: root)
        guard let bytes = Int(size), bytes < 1_048_576 else { return .tooLarge }
        return .decode(try await Command.run("git", ["cat-file", "blob", blob], at: root))
    }
}
