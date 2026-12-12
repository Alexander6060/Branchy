import Foundation

struct RepoAction: Identifiable {
    enum Kind: String {
        case branch = "Create Branch"
        case fromMain = "New from origin/main"
        case worktree = "Create Worktree"
        case checkout = "Switch Branch"
        case merge = "Merge"
        case rebase = "Rebase"
        case rename = "Rename Branch"
        case delete = "Delete Branch"
        case fetch = "Fetch"
        case pull = "Pull"
        case push = "Push"
        case publish = "Publish Branch"
        case remove = "Remove Worktree"
        case move = "Move Worktree"
        case lock = "Lock Worktree"
        case unlock = "Unlock Worktree"
        case repair = "Repair Worktrees"
        case prune = "Prune Missing Worktrees"
        case stash = "Stash Changes"
        case apply = "Apply Stash"
        case pop = "Pop Stash"
        case drop = "Drop Stash"
        case tag = "Create Tag"
        case untag = "Delete Tag"
        case pushTag = "Push Tag"
        case addRemote = "Add Remote"
        case deleteRemote = "Remove Remote"
        case remoteURL = "Change Remote URL"
        case restore = "Recover as Branch"
        case identity = "Set Commit Identity"
        case deleteRemoteBranch = "Delete Remote Branch"
        var destructive: Bool {
            [.remove, .prune, .delete, .drop, .untag, .deleteRemote, .deleteRemoteBranch].contains(self)
        }
    }

    let id = UUID()
    let kind: Kind
    let tree: Checkout
    var source: String
    var name = ""
    var destination = ""
    var remote: String
    var option = false
    var expectedObject: String?
    var expectedRef: String?
    var reviewedPush: PushDestination?
    var reviewedPrune: [Checkout] = []
    var previewKey: [String] { kind == .push || kind == .publish ? [source, name, remote] : [] }

    mutating func bind(_ ref: BranchRef?) {
        expectedRef = ref?.id
        expectedObject = ref?.oid
    }

    func pruneCandidates() async throws -> [Checkout] {
        let data = try await Git.run(["worktree", "list", "--porcelain", "-z", "--expire=now"], at: path)
        return Checkout.parse(data).filter { $0.unavailable != nil && !$0.locked }
    }
    // Snapshot the actual destination, including pushInsteadOf and pushurl rules.
    // A remote name by itself isn't a stable publishing target.
    struct PushDestination: Equatable {
        let remote: String
        private let url: String
        var label: String { Command.redacted(url.components(separatedBy: "?")[0]) }

        init(remote: String, at path: String) async throws {
            guard !remote.isEmpty, !remote.hasPrefix("-") else { throw BranchyError("Select a remote.") }
            self.remote = remote
            url = try await Git.line(["remote", "get-url", "--push", "--all", "--", remote], at: path)
            guard !url.isEmpty, !url.contains("\n") else {
                throw BranchyError("Choose a remote with a single push URL. Review multiple destinations in Terminal.")
            }
        }
    }

    var sendsToRemote: Bool { [.push, .publish, .pushTag, .deleteRemoteBranch].contains(kind) }

    var subject: String {
        switch kind {
        case .push, .publish: source
        case .checkout: option ? name : source
        case .branch, .fromMain: name
        case .delete: source
        case .deleteRemoteBranch: remote + "/" + source
        case .worktree: name.isEmpty ? (source.isEmpty ? tree.label : source) : name
        default: tree.label
        }
    }
    var progress: String {
        switch kind {
        case .pull: "Pulling \(subject)…"
        case .push: "Pushing \(subject)…"
        case .publish: "Publishing \(subject)…"
        case .fetch: "Fetching remotes…"
        case .fromMain: "Fetching origin/main for \(name)…"
        default: "\(kind.rawValue) · \(subject)…"
        }
    }
    var success: String { "\(kind.rawValue) completed · \(subject)" }
    var path: String { tree.path }

    init(_ kind: Kind, _ tree: Checkout, source: String = "", remote: String = "origin") {
        self.kind = kind
        self.tree = tree
        self.source = source
        self.remote = remote
    }

    func execute() async throws -> String? {
        guard tree.unavailable == nil else { throw BranchyError("This worktree is unavailable.") }
        try tree.identity?.verify()
        let result = try await Git.withWriteLock(at: path, expectedBranch: nil) {
            try await verifyCheckout()
            if let expectedObject,
                try await Git.line(["rev-parse", "--verify", "--end-of-options", expectedRef ?? source], at: path)
                    != expectedObject
            {
                throw BranchyError("The selected item changed. Refresh before trying again.")
            }
            if kind == .worktree || kind == .move {
                guard destination.hasPrefix("/"), !FileManager.default.fileExists(atPath: destination) else {
                    throw BranchyError("Choose a new folder using an absolute path.")
                }
                try CheckoutAccess.shared.verify(destination)
            }
            try await protectCheckout()
            try await perform()
            return kind == .worktree || kind == .move ? destination : ""
        }
        return result.isEmpty ? nil : result
    }

    func verifyCheckout() async throws {
        try tree.identity?.verify()
        guard !tree.bare else { return }
        guard try await Git.currentBranch(path) == tree.branch else {
            throw BranchyError("The checked-out branch changed. Refresh before continuing.")
        }
        let current = try? await Git.line(["rev-parse", "--verify", "HEAD"], at: path)
        let expected = tree.head.allSatisfy { $0 == "0" } ? nil : tree.head
        guard current == expected else {
            throw BranchyError("HEAD changed since you opened this action. Refresh and try again.")
        }
    }

    private func protectCheckout() async throws {
        guard !tree.bare,
            [.checkout, .merge, .rebase, .pull, .stash, .apply, .pop].contains(kind)
                || ([.branch, .fromMain].contains(kind) && option)
        else { return }
        let admin = try await Git.line(["rev-parse", "--absolute-git-dir"], at: path)
        try await checkLocalState(at: admin)
        if tree.detached && [.checkout, .branch, .fromMain].contains(kind) {
            try await Git.saveRecovery(tree.head, at: path)
        }
    }

    private func checkLocalState(at admin: String) async throws {
        guard PendingOperation.read(at: admin) == nil else {
            throw BranchyError("Finish or abort the current Git operation in Changes before continuing.")
        }
        try await Git.protectSkippedFiles(at: path)
    }

    private func removeWorktree() async throws {
        guard let identity = tree.identity, identity.admin != identity.common, !tree.bare else {
            throw BranchyError("Only a linked worktree can be removed.")
        }
        func checkRemoval() async throws {
            guard !Checkout.isBisecting(at: identity.admin) else {
                throw BranchyError("Finish the bisect in Terminal before removal.")
            }
            try await checkLocalState(at: identity.admin)
            try await requireClean(includeIgnored: true)
        }
        try await checkRemoval()
        if tree.detached {
            try await Git.saveRecovery(tree.head, at: path)
            // A reference-transaction hook can change the checkout or leave ignored files behind.
            try await verifyCheckout()
            try await checkRemoval()
        }
        _ = try await Git.run(["worktree", "remove", "--", path], at: path)
    }

    private func requireClean(includeIgnored: Bool = false) async throws {
        var args = ["status", "--porcelain=v1", "-z", "--untracked-files=all"]
        if includeIgnored { args.append("--ignored") }
        guard try await Git.run(args, at: path).isEmpty else {
            throw BranchyError(
                includeIgnored
                    ? "This folder contains modified, untracked or ignored files. Preserve them before removal."
                    : "Commit or stash local changes first, or create a separate worktree.")
        }
    }

    private func restoreStash() async throws {
        guard let stash = expectedObject else { throw BranchyError("Refresh and select a stash to restore.") }
        // The stash's first parent is its base. Walking the remaining parents
        // also covers the index and the optional root commit for untracked files.
        let changes = Git.pathsInHistory("\(stash)^1..\(stash)", mergeDiff: .firstParent)
        try await Git.protectIgnored(at: path, changes: changes)
        try await verifyCheckout()
        _ = try await Git.run(["stash", "apply", "--index", stash], at: path)
        guard kind == .pop else { return }

        // A concurrent push can renumber the stash list while Git restores files.
        do {
            let current = try await Git.line(["rev-parse", "--verify", "--end-of-options", source], at: path)
            guard current == stash else { throw BranchyError("The stash list changed.") }
            _ = try await Git.run(["stash", "drop", source], at: path)
        } catch {
            throw BranchyError("Changes were restored. Refresh to check the stash list. \(error.localizedDescription)")
        }
    }

    private func branchName(_ value: String) async throws {
        guard !value.hasPrefix("-"), !value.isEmpty, value != "HEAD",
            (try? await Git.line(["check-ref-format", "--branch", value], at: path)) == value
        else {
            throw BranchyError("Enter a valid Git branch name.")
        }
    }

    private func perform() async throws {
        func run(_ args: [String]) async throws { _ = try await Git.run(args, at: path) }
        let target = expectedRef ?? (source.isEmpty ? "HEAD" : source)
        switch kind {
        case .fromMain:
            try await branchName(name)
            if option { try await requireClean() }
            let tip = try await fetchMain()
            try await verifyCheckout()
            if option {
                try await requireClean()
                try await Git.protectSkippedFiles(at: path)
                try await run(["switch", "--no-track", "--no-overwrite-ignore", "-c", name, tip])
            } else {
                try await run(["branch", "--no-track", "--", name, tip])
            }
        case .branch, .restore:
            try await branchName(name)
            try await run(
                kind == .branch && option
                    ? ["switch", "--no-overwrite-ignore", "-c", name, target] : ["branch", "--", name, target])
        case .worktree:
            if !name.isEmpty { try await branchName(name) }
            guard !destination.isEmpty else { throw BranchyError("Choose a destination folder.") }
            let flags = name.isEmpty ? (option ? ["--detach"] : []) : ["-b", name]
            try await run(["worktree", "add"] + flags + ["--", destination, flags.isEmpty ? source : target])
        case .checkout:
            try await requireClean()
            if option {
                try await branchName(name)
                try await run(["switch", "--no-overwrite-ignore", "--track", "-c", name, source])
            } else {
                try await run(["switch", "--no-overwrite-ignore", "--no-guess", "--", source])
            }
        case .rename:
            try await branchName(name)
            try await run(["branch", "-m", "--", source, name])
        case .delete:
            try await branchName(source)
            guard expectedRef == "refs/heads/" + source, let expectedObject else {
                throw BranchyError("Refresh and select a local branch before deleting.")
            }
            try await Git.saveRecovery(expectedObject, at: path)
            try await run(["branch", "-d", "--", source])
        case .merge, .rebase:
            try await requireClean()
            try await Git.protectIgnored(at: path, changes: Git.pathsInHistory("HEAD..." + target))
            if kind == .merge {
                try await run(
                    ["merge", "--no-overwrite-ignore", "--no-edit"] + (option ? ["--squash"] : []) + ["--", target])
            } else {
                try await Git.saveRecovery(tree.head, at: path)
                try await run(["rebase", "--no-update-refs", target])
            }
        case .fetch:
            try await run(["fetch", "--all", "--no-recurse-submodules"])
        case .pull:
            try await requireClean()
            let tip = try await fetchUpstream()
            try await Git.protectIgnored(
                at: path, changes: ["diff", "--name-only", "--no-renames", "-z", "HEAD", tip, "--"])
            try await Git.protectSkippedFiles(at: path)
            try await requireClean()
            try await verifyCheckout()
            try await run(["merge", "--no-overwrite-ignore", "--no-autostash", "--no-squash", "--ff-only", "--", tip])
        case .push, .publish, .pushTag, .deleteRemoteBranch:
            var flags = ["push", "--no-follow-tags", "--no-recurse-submodules"]
            let spec: String
            if kind == .pushTag {
                spec = "refs/tags/\(source):refs/tags/\(source)"
            } else if kind == .deleteRemoteBranch {
                try await verifyRemoteDeletion()
                guard let expectedObject else { throw BranchyError("Fetch the remote branch first.") }
                flags.append("--force-with-lease=refs/heads/\(source):\(expectedObject)")
                spec = ":refs/heads/\(source)"
            } else {
                try await branchName(source)
                try await branchName(name)
                guard expectedRef == "refs/heads/\(source)", let expectedObject else {
                    throw BranchyError("Refresh and select a branch to push.")
                }
                spec = "\(expectedObject):refs/heads/\(name)"
            }
            guard let reviewedPush, try await PushDestination(remote: remote, at: path) == reviewedPush else {
                throw BranchyError("The push destination changed. Reopen the action to review the current URL.")
            }
            try await run(flags + ["--", remote, spec])
            if kind == .publish { try await setPublishedUpstream() }
        case .remove:
            try await removeWorktree()
        case .move:
            try await run(["worktree", "move", "--", path, destination])
        case .lock, .unlock:
            try await run(["worktree", kind == .lock ? "lock" : "unlock", "--", path])
        case .repair: try await run(["worktree", "repair"])
        case .prune:
            guard !reviewedPrune.isEmpty, try await pruneCandidates() == reviewedPrune else {
                throw BranchyError("The missing worktrees changed. Review the list again before pruning.")
            }
            try await run(["worktree", "prune", "--expire", "now"])
        case .stash:
            try await run(["stash", "push"] + (option ? ["-u"] : []) + (name.isEmpty ? [] : ["-m", name]))
        case .apply, .pop: try await restoreStash()
        case .drop: try await run(["stash", "drop", source])
        case .tag: try await run(["tag", "--", name, target])
        case .untag: try await run(["tag", "-d", "--", source])
        case .addRemote: try await run(["remote", "add", "--", name, try validatedRemote(destination)])
        case .remoteURL: try await run(["remote", "set-url", "--", source, try validatedRemote(destination)])
        case .deleteRemote: try await run(["remote", "remove", "--", source])
        case .identity:
            try await run(["config", "--local", "user.name", name])
            try await run(["config", "--local", "user.email", destination])
        }
    }
}

func validatedRemote(_ value: String) throws -> String {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, !trimmed.hasPrefix("-"), !trimmed.contains("::"),
        !trimmed.contains("\n"), !trimmed.contains("\0")
    else {
        throw BranchyError("Enter a Git remote URL or local path.")
    }
    if trimmed.contains("://") {
        guard let url = URL(string: trimmed), let scheme = url.scheme,
            ["https", "http", "ssh", "git", "file"].contains(scheme.lowercased()), url.password == nil
        else {
            throw BranchyError("Use a Git URL without embedded passwords.")
        }
    }
    return trimmed
}
