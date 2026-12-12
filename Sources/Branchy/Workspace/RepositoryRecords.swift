import Foundation

enum RepositorySection: String, Identifiable, CaseIterable {
    case worktrees = "Worktrees"
    case stashes = "Stashes"
    case tags = "Tags"
    case remotes = "Remotes"
    case recovery = "Recovery"
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .worktrees: "arrow.triangle.branch"
        case .stashes: "archivebox"
        case .tags: "tag"
        case .remotes: "network"
        case .recovery: "clock.arrow.circlepath"
        }
    }

    var emptyHint: String {
        switch self {
        case .worktrees: "Refresh to check the folders linked to this repository."
        case .stashes: "Stash unfinished changes to return to them later."
        case .tags: "Tag a commit to mark a release or milestone."
        case .remotes: "Add a remote to fetch, pull and push branches."
        case .recovery: "Saved commits and this worktree’s reflog will appear here."
        }
    }

    func records(at path: String) async throws -> [RepositoryRecord] {
        switch self {
        case .worktrees: return []  // Checkout state comes from the shared repository snapshot.
        case .remotes:
            let entries = try await Git.run(["remote", "-v"], at: path)
            return entries.split(separator: "\n").compactMap {
                let fields = $0.split(separator: "\t", maxSplits: 1)
                guard fields.count == 2, fields[1].hasSuffix(" (fetch)") else { return nil }
                let endpoint = fields[1].dropLast(8)
                let url = endpoint.contains("://") ? endpoint.prefix { $0 != "?" && $0 != "#" } : endpoint
                return RepositoryRecord(key: String(fields[0]), detail: Command.redacted(String(url)))
            }
        case .tags:
            return try await refs(
                [
                    "for-each-ref", "--sort=-creatordate", "--format=%(refname:strip=2)%09%(objectname)%09%(subject)",
                    "refs/tags",
                ], path)
        case .stashes:
            return try await refs(["stash", "list", "--format=%gd%x09%H%x09%gs"], path)
        case .recovery:
            async let backups = refs(
                [
                    "for-each-ref", "--sort=-creatordate", "--format=%(refname)%09%(objectname)%09%(subject)",
                    "refs/branchy/recovery",
                ], path)
            async let log = refs(["reflog", "show", "-300", "--format=%gd%x09%H%x09%gs"], path)
            let saved = try await backups
            do { return saved + (try await log) } catch {
                if !saved.isEmpty { return saved }
                throw error
            }
        }
    }

    private func refs(_ args: [String], _ path: String) async throws -> [RepositoryRecord] {
        let data = try await Git.run(args, at: path)
        return data.split(separator: "\n").compactMap {
            let fields = $0.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3 else { return nil }
            return RepositoryRecord(key: String(fields[0]), detail: String(fields[2]), object: String(fields[1]))
        }
    }
}

struct RepositoryRecord: Identifiable {
    let key: String
    let detail: String
    var object: String?
    var id: String { key }

    func matches(_ query: String) -> Bool {
        query.isEmpty || key.localizedCaseInsensitiveContains(query) || detail.localizedCaseInsensitiveContains(query)
            || object?.localizedCaseInsensitiveContains(query) == true
    }

    // A subsequent stash push can renumber stash@{n} before the diff loads.
    func stashDiff(at path: String) async throws -> String {
        guard let object else { throw BranchyError("Refresh and select a stash to inspect.") }
        return try await Git.run(["stash", "show", "--include-untracked", "-p", object], at: path)
    }
}
