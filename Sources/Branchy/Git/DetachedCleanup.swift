import Foundation

// Freeze the candidate list at click time. A newly created worktree must never join a running cleanup.
struct DetachedCleanup {
    let candidates: [Checkout]

    init(_ repo: Repository) {
        candidates = repo.trees.dropFirst().filter { $0.detached && $0.worktreeRemovalBlock == nil }
    }

    struct Report {
        let removed: Int
        let failures: [String]
    }

    func execute() async -> Report {
        var failures = [String]()
        // These writes share a Git directory. Let each removal revalidate the checkout under its write lock.
        for tree in candidates {
            do {
                _ = try await RepoAction(.remove, tree).execute()
            } catch {
                failures.append("\(tree.path)\n\(error.localizedDescription)")
            }
        }
        return Report(removed: candidates.count - failures.count, failures: failures)
    }
}
