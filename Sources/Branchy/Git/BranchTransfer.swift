import Foundation

extension RepoAction {
    // A conflicting push route needs an explicit choice. A stale tracking
    // snapshot must never turn a push into a first publication or vice versa.
    func automaticPushDestination() async throws -> PushDestination? {
        try tree.identity?.verify()
        let config = try await Git.run(["config", "--null", "--list"], at: path).split(separator: "\0")
        func values(_ key: String) -> [String] {
            config.compactMap { entry in
                guard entry.hasPrefix(key + "\n") else { return nil }
                return String(entry.dropFirst(key.count + 1))
            }
        }
        let tracking = values("branch.\(source).remote")
        let merge = values("branch.\(source).merge")
        if kind == .publish {
            let remotes = try await Git.line(["remote"], at: path)
            guard remotes == remote, tracking.isEmpty, merge.isEmpty else {
                throw BranchyError("Check the branch’s upstream and refresh before publishing.")
            }
        } else if tracking != [remote] || merge != ["refs/heads/\(name)"] {
            throw BranchyError("The upstream changed. Refresh before pushing.")
        }
        let preferred = values("branch.\(source).pushremote").last ?? values("remote.pushdefault").last
        guard preferred == nil || preferred == remote, values("remote.\(remote).push").isEmpty else { return nil }
        // Our explicit refspec bypasses Git's default same-name check. Only
        // upstream mode chooses a differently named tracking branch for push.
        switch values("push.default").last?.lowercased() ?? "simple" {
        case "upstream", "tracking": break
        case "simple", "current", "matching":
            guard source == name else { return nil }
        default: return nil
        }
        return try await PushDestination(remote: remote, at: path)
    }

    func fetchMain() async throws -> String {
        // Pin the fetched commit. Creating a topic must not make origin/main its push target.
        guard try await Git.line(["remote"], at: path).split(separator: "\n").contains("origin") else {
            throw BranchyError("Add the origin remote before creating a branch from origin/main.")
        }
        try await verifyMainMapping()
        return try await fetchBranch("refs/heads/main", from: "origin", into: "refs/remotes/origin/main")
    }

    func fetchUpstream() async throws -> String {
        let branch = "branch.\(tree.branch)"
        let origin = try await Git.line(["config", "--get-all", "\(branch).remote"], at: path)
        let ref = try await Git.line(["config", "--get-all", "\(branch).merge"], at: path)
        guard !origin.isEmpty, !origin.contains("\n"), ref.hasPrefix("refs/heads/"), !ref.contains("\n"),
            source.isEmpty || (origin == remote && ref == source)
        else { throw BranchyError("Check the branch’s upstream and refresh before pulling.") }

        if origin == "." { return try await Git.line(["rev-parse", "--verify", ref], at: path) }
        let upstream = try await Git.line(
            ["for-each-ref", "--format=%(upstream)", "refs/heads/\(tree.branch)"], at: path)
        guard upstream.hasPrefix("refs/remotes/"), !upstream.contains("\n") else {
            throw BranchyError("Configure a remote-tracking branch before pulling.")
        }
        return try await fetchBranch(ref, from: origin, into: upstream)
    }

    private func fetchBranch(_ ref: String, from origin: String, into upstream: String) async throws -> String {
        // Fetch only the selected branch. A deleted upstream must fail instead
        // of fast-forwarding to the last cached tip of a stale tracking ref.
        _ = try await Git.run(
            [
                "fetch", "--no-recurse-submodules", "--no-prune", "--no-tags", "--refmap=", "--", origin,
                "+\(ref):\(upstream)",
            ], at: path)
        return try await Git.line(["rev-parse", "--verify", upstream], at: path)
    }

    // Git cannot infer an upstream from a literal commit ID. Push the exact
    // selected commit first, then bind the branch only if it still matches.
    func setPublishedUpstream() async throws {
        let upstream = "refs/remotes/\(remote)/\(name)"
        do {
            guard try await Git.line(["rev-parse", "--verify", "refs/heads/\(source)"], at: path) == expectedObject,
                try await Git.line(["rev-parse", "--verify", upstream], at: path) == expectedObject,
                try await PushDestination(remote: remote, at: path) == reviewedPush
            else { throw BranchyError("The branch or destination changed.") }
            _ = try await Git.run(["branch", "--set-upstream-to=\(upstream)", "--", source], at: path)
        } catch {
            throw BranchyError(
                "Pushed to \(remote)/\(name), but couldn’t set the upstream. \(error.localizedDescription)")
        }
    }
}
