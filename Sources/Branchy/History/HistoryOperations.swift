import Foundation

struct HistoryStep: Identifiable, Equatable, Sendable {
    enum Action: String, CaseIterable, Sendable {
        case pick, reword, edit, squash, fixup, drop

        var help: String {
            switch self {
            case .pick: "Apply the commit."
            case .reword: "Replace the commit message."
            case .edit: "Pause to edit this commit. Amend in Changes, then continue the rebase."
            case .squash: "Combine with the previous commit and keep both messages."
            case .fixup: "Fold changes into the previous commit and discard this message."
            case .drop: "Remove this commit and its changes."
            }
        }
    }

    let id: String
    var message: String
    var action: Action = .pick
    var subject: String { String(message.split(separator: "\n").first ?? "Untitled commit") }
    var draft: CommitMessage {
        get { CommitMessage(parsing: message) }
        set { message = newValue.text }
    }

    static func range(after base: String, through head: String, at path: String) async throws -> [Self] {
        guard base != head else { throw BranchyError("Select an earlier commit. The rebase starts after that commit.") }
        guard try await Git.line(["merge-base", base, head], at: path) == base else {
            throw BranchyError("Choose an ancestor of the checked-out branch as the rebase base.")
        }
        let args = [
            "log", "--no-show-signature", "--no-notes", "--reverse", "--topo-order",
            "--pretty=tformat:%H%x00%P%x00%B", "-z", "\(base)..\(head)", "--",
        ]
        let raw = try await Git.run(args, at: path)
        let values = raw.split(separator: "\0", omittingEmptySubsequences: false)
        guard (values.count - 1).isMultiple(of: 3) else { throw BranchyError("Incomplete commit range.") }
        return try stride(from: 0, to: values.count - 1, by: 3).map { index in
            guard !values[index + 1].contains(" ") else {
                throw BranchyError(
                    "This range contains a merge. Choose a base after the last merge to keep its history intact.")
            }
            let message = values[index + 2]
            return Self(
                id: String(values[index]),
                message: String(message.last?.isNewline == true ? message.dropLast() : message))
        }
    }

    static func validate(_ steps: [Self]) throws {
        guard let first = steps.first(where: { $0.action != .drop }) else {
            throw BranchyError("Keep at least one commit. To remove the entire range, choose Reset instead.")
        }
        if first.action == .fixup || first.action == .squash {
            throw BranchyError("The first commit needs a previous commit to squash or fix up.")
        }
        // Existing commits are replayed by ID. Apply the editor limits only
        // to a replacement message the developer has chosen to write.
        for step in steps where step.action == .reword && !step.draft.isValid {
            throw BranchyError("Check the summary and description for \(step.id.prefix(7)).")
        }
    }

    // Keep text out of shell commands. Git owns the copied message files until
    // rebase completes, so rewords still apply after a conflict or an edit stop.
    static func run(_ steps: [Self], base: String, at path: String) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: directory) }
        var todo = ""
        for (index, step) in steps.enumerated() {
            if step.action == .reword {
                let filename = "message-\(index)"
                try step.message.write(
                    to: directory.appendingPathComponent(filename), atomically: true, encoding: .utf8)
                // Git still runs the next exec after a conflicted pick is skipped.
                // A worktree-local rebase label records the actual pre-pick tip.
                let checkpoint = "branchy-before-reword-\(index)"
                todo += "label \(checkpoint)\n"
                todo += "pick \(step.id)\n"
                todo += "exec before=$(git rev-parse --verify refs/rewritten/\(checkpoint))"
                todo += " && after=$(git rev-parse --verify HEAD)"
                todo += " && if test \"$before\" != \"$after\"; then"
                todo += " test \"$before\" = \"$(git rev-parse --verify HEAD^)\""
                todo +=
                    " && git commit --amend --file=\"$(git rev-parse --git-path rebase-merge/branchy/\(filename))\"; fi\n"
            } else {
                todo += "\(step.action.rawValue) \(step.id)\n"
            }
        }
        try todo.write(to: directory.appendingPathComponent("todo"), atomically: true, encoding: .utf8)
        let editor =
            #"/bin/sh -c 'd="$(dirname "$1")" && /bin/cp -R "$BRANCHY_SEQUENCE" "$d/branchy" && /bin/cp "$d/branchy/todo" "$1"' branchy"#
        let args = [
            "rebase", "--interactive", "--no-autostash", "--no-autosquash", "--no-update-refs",
            "--no-rebase-merges", "--reapply-cherry-picks", "--empty=keep", base,
        ]
        _ = try await Git.run(
            args, at: path, environment: ["GIT_SEQUENCE_EDITOR": editor, "BRANCHY_SEQUENCE": directory.path])
    }
}

struct HistoryOperation: Sendable {
    enum Kind: String, Identifiable, Sendable {
        case branch = "New branch"
        case tag = "New tag"
        case cherryPick = "Cherry-pick"
        case revert = "Revert"
        case reset = "Reset"
        case rebase = "Interactive rebase"
        var id: String { rawValue }
    }

    enum Reset: String, CaseIterable, Sendable {
        case soft, mixed, hard
        var effect: String {
            switch self {
            case .soft: "Move the branch and keep the changes staged."
            case .mixed: "Move the branch and keep the changes unstaged."
            case .hard: "Replace tracked files and the index with the selected commit."
            }
        }
    }

    let path: String
    let branch: String
    let head: String?
    let commit: HistoryCommit
    let kind: Kind
    var name = ""
    var reset: Reset = .mixed
    var mainline = 1
    var steps = [HistoryStep]()

    var rewrites: Bool { kind == .reset || kind == .rebase }
    var createsRef: Bool { kind == .branch || kind == .tag }

    var explanation: String {
        switch kind {
        case .branch: "Create a local branch at this commit. The current folder stays on \(branch)."
        case .tag: "Create a lightweight local tag at this commit."
        case .cherryPick: "Apply the changes in this commit as a new commit on \(branch)."
        case .revert: "Create a new commit on \(branch) that undoes the changes in this commit."
        case .reset: reset.effect
        case .rebase: "Replay the following commits on \(commit.shortID), oldest first."
        }
    }

    func perform() async throws -> String {
        // Creating a ref targets an immutable commit, including in a bare repository.
        try await Git.withWriteLock(at: path, expectedBranch: createsRef ? nil : branch) {
            if createsRef {
                let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty, !value.hasPrefix("-") else { throw BranchyError("Enter a valid name.") }
                let prefix = kind == .branch ? "refs/heads/" : "refs/tags/"
                _ = try await Git.run(["check-ref-format", prefix + value], at: path)
                _ = try await Git.run([kind == .branch ? "branch" : "tag", "--", value, commit.id], at: path)
                return "Created \(value) at \(commit.shortID)."
            }
            guard let head else { throw BranchyError("This checkout has no commits.") }
            guard commit.parents.count <= 1 || commit.parents.indices.contains(mainline - 1) else {
                throw BranchyError("Choose a mainline parent.")
            }
            if kind == .rebase {
                try HistoryStep.validate(steps)
                let current = try await HistoryStep.range(after: commit.id, through: head, at: path)
                guard current.map(\.id).sorted() == steps.map(\.id).sorted() else {
                    throw BranchyError("The commit range changed. Refresh and review it again.")
                }
            }
            if kind != .reset || reset == .hard {
                try await Git.protectSkippedFiles(at: path)
                try await Git.protectIgnored(at: path, changes: changedPaths(head: head))
            }
            let dir = try await Git.line(["rev-parse", "--absolute-git-dir"], at: path)
            guard PendingOperation.read(at: dir) == nil else {
                throw BranchyError("Finish or abort the current operation in Changes first.")
            }
            let status = try await Git.run(
                [
                    "status", "--porcelain=v2", "-z", "--branch", "--no-ahead-behind",
                    "--untracked-files=normal",
                ], at: path)
            let changes = try ChangeSet(porcelain: status)
            guard changes.head == head, changes.branch == branch else {
                throw BranchyError("HEAD changed. Refresh and review the latest history.")
            }
            guard changes.files.isEmpty else {
                throw BranchyError("Commit or stash your changes, including untracked files, and try again.")
            }
            if rewrites {
                try await Git.saveRecovery(head, at: path)
            }
            switch kind {
            case .rebase:
                try await HistoryStep.run(steps, base: commit.id, at: path)
                if PendingOperation.read(at: dir) != nil { return "Rebase paused. Open Changes to edit or continue." }
            case .reset:
                _ = try await Git.run(["reset", "--" + reset.rawValue, commit.id, "--"], at: path)
            case .cherryPick, .revert:
                let parent = commit.parents.count > 1 ? ["--mainline", String(mainline)] : []
                let command = kind == .revert ? "revert" : "cherry-pick"
                _ = try await Git.run([command, "--no-edit"] + parent + [commit.id], at: path)
            default: break
            }
            return "\(kind.rawValue) completed on \(branch)."
        }
    }

    private func changedPaths(head: String) -> [String] {
        switch kind {
        case .rebase: return Git.pathsInHistory("\(commit.id)..\(head)")
        case .reset: return ["diff", "--name-only", "--no-renames", "-z", head, commit.id, "--"]
        default:
            let delta = commit.parents.count > 1 ? [commit.parents[mainline - 1], commit.id] : [commit.id]
            return ["diff-tree", "--root", "-r", "--no-commit-id", "--name-only", "--no-renames", "-z"] + delta
        }
    }
}
