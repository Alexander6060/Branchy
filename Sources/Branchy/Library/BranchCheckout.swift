import Foundation

extension Repository {
    func remoteName(for ref: BranchRef) -> String? {
        guard ref.remote else { return nil }
        return remotes.filter { ref.name.hasPrefix($0 + "/") }.max { $0.count < $1.count }
    }

    // Selecting a remote can reuse its tracking branch. Never guess based
    // solely on the suffix: an unrelated local branch may have the same name.
    func checkoutTarget(for ref: BranchRef) -> CheckoutTarget {
        if !ref.remote { return .local(ref, owner: tree(for: ref)) }
        guard let remote = remoteName(for: ref) else { return .unavailable }
        let name = String(ref.name.dropFirst(remote.count + 1))
        let tracking = branches.filter {
            $0.upstreamRemote == remote && $0.upstreamRef == "refs/heads/" + name
        }
        if let local = tracking.first(where: { $0.name == name }) ?? (tracking.count == 1 ? tracking.first : nil) {
            return .local(local, owner: tree(for: local))
        }
        return .track(ref, name: name, needsName: branches.contains { $0.name == name } || !tracking.isEmpty)
    }
}

enum CheckoutTarget {
    case local(BranchRef, owner: Checkout?)
    case track(BranchRef, name: String, needsName: Bool)
    case unavailable

    func action(in tree: Checkout, named newName: String = "") -> RepoAction? {
        var action: RepoAction
        switch self {
        case .unavailable, .local(_, .some): return nil
        case .local(let ref, nil):
            action = RepoAction(.checkout, tree, source: ref.name)
            action.bind(ref)
        case .track(let ref, let name, let needsName):
            guard !needsName || !newName.isEmpty else { return nil }
            action = RepoAction(.checkout, tree, source: ref.id)
            action.option = true
            action.name = newName.isEmpty ? name : newName
            action.bind(ref)
        }
        return action
    }
}
