import Foundation

extension RepoAction {
    func verifyRemoteDeletion() async throws {
        let mapping = RemoteBranchMapping(remote: remote, branch: source)
        guard expectedRef == mapping.tracking, let expectedObject, !expectedObject.isEmpty else {
            throw BranchyError("Refresh and select the remote branch before deleting.")
        }
        try await mapping.verify(at: path, requireMapping: true)
    }

    func verifyMainMapping() async throws {
        // A single-branch clone may never have fetched main. The explicit fetch
        // can create its tracking ref, but must not overwrite another mapping.
        try await RemoteBranchMapping(remote: "origin", branch: "main").verify(at: path, requireMapping: false)
    }
}

// A remote-tracking ref is the destination of a fetch refspec. Its suffix
// only names a branch on the server when the mapping actually says so.
private struct RemoteBranchMapping {
    let remote: String
    let branch: String
    var tracking: String { "refs/remotes/\(remote)/\(branch)" }
    private var source: String { "refs/heads/\(branch)" }

    func verify(at path: String, requireMapping: Bool) async throws {
        let mismatch = BranchyError(
            "Cannot verify which remote branch maps to \(remote)/\(branch). Check the fetch refspecs in Git."
        )
        let config = try await Git.run(["config", "--null", "--list"], at: path)
        var matched = false
        for entry in config.split(separator: "\0") {
            guard let newline = entry.firstIndex(of: "\n") else { continue }
            let key = entry[..<newline]
            guard key.hasPrefix("remote."), key.hasSuffix(".fetch") else { continue }
            let owner = key.dropFirst("remote.".count).dropLast(".fetch".count)
            var spec = entry[entry.index(after: newline)...]
            if spec.first == "^" {
                if owner == remote, capture(spec.dropFirst(), in: source) != nil { throw mismatch }
                continue
            }
            if spec.first == "+" { spec = spec.dropFirst() }
            guard let colon = spec.firstIndex(of: ":") else { continue }
            let destination = spec[spec.index(after: colon)...]
            guard let wildcard = capture(destination, in: tracking) else {
                // Distinct remote refs can alias the same loose ref on macOS.
                if capture(destination.lowercased()[...], in: tracking.lowercased()) != nil { throw mismatch }
                continue
            }
            let mapped = spec[..<colon].replacingOccurrences(of: "*", with: wildcard)
            guard owner.utf8.elementsEqual(remote.utf8), mapped.utf8.elementsEqual(source.utf8) else { throw mismatch }
            matched = true
        }
        guard matched || !requireMapping else { throw mismatch }
        // Fetch may otherwise follow a symbolic ref and update another branch.
        if (try? await Git.line(["symbolic-ref", "--quiet", tracking], at: path)) != nil { throw mismatch }
    }

    // A Git refspec wildcard matches across slashes and can occur mid-name.
    private func capture(_ pattern: Substring, in ref: String) -> String? {
        guard let star = pattern.firstIndex(of: "*") else { return pattern == ref ? "" : nil }
        let prefix = pattern[..<star]
        let suffix = pattern[pattern.index(after: star)...]
        guard ref.hasPrefix(prefix), ref.hasSuffix(suffix), ref.count >= prefix.count + suffix.count else { return nil }
        return String(ref.dropFirst(prefix.count).dropLast(suffix.count))
    }
}
