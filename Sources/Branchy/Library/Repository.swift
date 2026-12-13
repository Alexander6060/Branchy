import Foundation

struct Checkout: Identifiable, Equatable, Sendable {
    let path: String
    var head = ""
    var branch = "HEAD"
    var bare = false
    var locked = false
    var unavailable: String?
    var identity: CheckoutIdentity?
    var changes = 0
    var conflicts = 0
    var ahead = 0
    var behind = 0
    var operation: String?
    var bisecting = false
    var id: String { path }
    var ready: Bool { unavailable == nil && !bare }
    var detached: Bool { branch == "HEAD" && !bare }
    var label: String {
        if bare { return "Bare repository" }
        return detached ? "Detached · " + head.prefix(7) : branch
    }

    // Deletion still rechecks the Git state, including ignored files, at execution time.
    var worktreeRemovalBlock: String? {
        if let unavailable { return unavailable }
        if bare { return "Bare repositories have no working folder to remove." }
        if locked { return "Unlock this worktree before removal." }
        if bisecting { return "Finish the bisect in Terminal before removal." }
        if operation != nil { return "Finish or abort the current operation before removal." }
        if changes > 0 { return "Commit or stash your changes before removal." }
        return nil
    }

    // A bisect has worktree-local state even when HEAD and the index look clean.
    static func isBisecting(at admin: String) -> Bool {
        FileManager.default.fileExists(atPath: admin + "/BISECT_START")
    }

    static func parse(_ raw: String) -> [Self] {
        raw.components(separatedBy: "\0\0").compactMap { record in
            let fields = record.components(separatedBy: "\0")
            guard let first = fields.first, first.hasPrefix("worktree ") else { return nil }
            var tree = Self(path: String(first.dropFirst(9)))
            for field in fields.dropFirst() {
                let parts = field.split(separator: " ", maxSplits: 1)
                let value = parts.count > 1 ? String(parts[1]) : ""
                switch parts.first {
                case "HEAD": tree.head = value
                case "branch": tree.branch = String(value.dropFirst("refs/heads/".count))
                case "bare": tree.bare = true
                case "locked": tree.locked = true
                case "prunable": tree.unavailable = value.isEmpty ? "Missing worktree" : value
                default: break
                }
            }
            return tree
        }
    }

    mutating func applyStatus(_ raw: String) {
        var skipOriginalPath = false
        for record in raw.utf8.split(separator: 0) {
            if skipOriginalPath {
                skipOriginalPath = false
                continue
            }
            if record.starts(with: "# branch.ab ".utf8) {
                let record = String(decoding: record, as: UTF8.self)
                let counts = record.split(separator: " ").suffix(2).map { Int($0.dropFirst()) ?? 0 }
                if counts.count == 2 {
                    ahead = counts[0]
                    behind = counts[1]
                }
            } else if record.first != UInt8(ascii: "#") {
                changes += 1
                if record.first == UInt8(ascii: "u") { conflicts += 1 }
                skipOriginalPath = record.first == UInt8(ascii: "2")
            }
        }
    }

    fileprivate func inspecting(in origin: GitDirectories, excluding exclusions: [String], approved: CheckoutIdentity?)
        async -> Self
    {
        var copy = self
        // A missing, excluded or replaced checkout keeps its old approval across refreshes.
        copy.identity = approved
        guard unavailable == nil else { return copy }
        if Discovery.isExcluded(path, from: exclusions) {
            copy.unavailable = "Excluded in Settings"
            return copy
        }
        do {
            try approved?.verify()
            let location = path.utf8.elementsEqual(origin.path.utf8) ? origin : try await GitDirectories(path)
            guard location.common == origin.common else { throw BranchyError("Repository has moved") }
            let dir = location.admin
            let current = try CheckoutIdentity(path: path, admin: dir, common: location.common)
            if let approved, approved != current { throw BranchyError("Worktree changed. Review this folder again.") }
            copy.identity = current
            if bare { return copy }
            copy.operation = PendingOperation.read(at: dir)?.operation.rawValue
            copy.bisecting = Self.isBisecting(at: dir)
            copy.applyStatus(try await Git.run(["status", "--porcelain=v2", "--branch", "-z"], at: path))
        } catch { copy.unavailable = error.localizedDescription }
        return copy
    }
}

// Share the opening checkout's lookup with its status read. Linked worktrees
// each need their own admin directory, even when their common directory matches.
private struct GitDirectories: Sendable {
    let path: String
    let common: String
    let admin: String

    init(_ path: String) async throws {
        self.path = path
        let raw = try await Git.line(
            ["rev-parse", "--path-format=absolute", "--git-common-dir", "--absolute-git-dir"], at: path)
        let fields = raw.gitFields("\n")
        if fields.count == 2 {
            common = Discovery.canonical(String(fields[0]))
            admin = String(fields[1])
        } else {
            // rev-parse has no NUL separator. Ask separately for paths containing newlines.
            common = try await Git.commonDirectory(path)
            admin = try await Git.line(["rev-parse", "--absolute-git-dir"], at: path)
        }
    }
}

struct BranchRef: Identifiable, Hashable, Sendable {
    let name: String
    let upstream: String
    let remote: Bool
    let oid: String
    let upstreamRemote: String
    let upstreamRef: String
    var id: String { (remote ? "refs/remotes/" : "refs/heads/") + name }

    static func parse(_ raw: String) -> [Self] {
        raw.gitFields("\n", omittingEmpty: true).compactMap { line in
            let parts = line.gitFields("\t")
            guard parts.count == 6, parts[2].isEmpty else { return nil }
            let remote = parts[0].hasPrefix("refs/remotes/")
            let prefix = remote ? "refs/remotes/" : "refs/heads/"
            guard parts[0].hasPrefix(prefix) else { return nil }
            return Self(
                name: String(parts[0].dropFirst(prefix.count)), upstream: String(parts[1]), remote: remote,
                oid: String(parts[3]), upstreamRemote: String(parts[4]), upstreamRef: String(parts[5]))
        }
    }
}

struct Repository: Identifiable, Equatable, Sendable {
    let id: String
    var trees: [Checkout]
    let refs: [BranchRef]
    var remotes: [String]
    private var locals = [String: Int]()
    private var tracking = [Upstream: [Int]]()

    private struct Upstream: Hashable, Sendable {
        let remote: String
        let ref: String
    }

    init(id: String, trees: [Checkout], refs: [BranchRef], remotes: [String]) {
        self.id = id
        self.trees = trees
        self.refs = refs
        self.remotes = remotes
        for (index, ref) in refs.enumerated() where !ref.remote {
            locals[ref.name] = index
            if !ref.upstreamRemote.isEmpty {
                let key = Upstream(remote: ref.upstreamRemote, ref: ref.upstreamRef)
                tracking[key, default: []].append(index)
            }
        }
    }

    func localBranch(_ name: String) -> BranchRef? { locals[name].map { refs[$0] } }

    func trackingBranches(remote: String, ref: String) -> [BranchRef] {
        (tracking[Upstream(remote: remote, ref: ref)] ?? []).map { refs[$0] }
    }

    private var defaultTree: Checkout? { trees.first(where: \.ready) ?? trees.first }
    var defaultPath: String { defaultTree?.path ?? id }
    var name: String { URL(fileURLWithPath: trees.first?.path ?? id, isDirectory: true).lastPathComponent }
    var branches: [BranchRef] { refs.filter { !$0.remote } }
    var remoteBranches: [BranchRef] { refs.filter(\.remote) }

    func actionTarget(preferring selection: String) -> Checkout? {
        trees.first { $0.path == selection && $0.ready } ?? defaultTree
    }

    func tracks(_ tree: Checkout) -> Bool {
        localBranch(tree.branch)?.upstream.isEmpty == false
    }

    func tree(for ref: BranchRef) -> Checkout? {
        guard !ref.remote else { return nil }
        return trees.first { !$0.bare && !$0.detached && $0.branch == ref.name }
    }

    // Scans often include every linked checkout. Read status and refs once per common directory.
    static func open(_ paths: [String], exclusions: [String], approvals: [String: CheckoutIdentity]? = nil) async
        -> [Result<Self, Error>]
    {
        let excluded = exclusions.map(Discovery.canonical)
        let locations = await paths.concurrentMap(limit: 4) { path -> Result<GitDirectories, Error> in
            do {
                if let approvals {
                    guard let saved = approvals[path], saved.path == path else {
                        throw BranchyError("Reopen this repository to confirm its location.")
                    }
                    try saved.verify()
                }
                let location = try await resolve(path, exclusions: excluded)
                if let saved = approvals?[path], saved.common != location.common {
                    throw BranchyError("The Git directory changed. Reopen this repository to review it.")
                }
                return .success(location)
            } catch { return .failure(error) }
        }
        var seen = Set<String>()
        let unique = locations.compactMap { try? $0.get() }.filter { seen.insert($0.common).inserted }
        let projects = await unique.concurrentMap(limit: 3) { location -> (String, Result<Self, Error>) in
            do {
                let repo = try await inspect(location, exclusions: excluded, approvals: approvals ?? [:])
                return (location.common, .success(repo))
            } catch { return (location.common, .failure(error)) }
        }
        let byID = Dictionary(uniqueKeysWithValues: projects)
        return locations.map { location in
            location.flatMap { byID[$0.common] ?? .failure(CancellationError()) }
        }
    }

    static func load(path: String, exclusions: [String]) async throws -> Self {
        let excluded = exclusions.map(Discovery.canonical)
        let location = try await resolve(path, exclusions: excluded)
        return try await inspect(location, exclusions: excluded)
    }

    var approvals: [String: CheckoutIdentity] {
        Dictionary(trees.compactMap(\.identity).map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
    }

    func reloaded(exclusions: [String]) async throws -> Self {
        let excluded = exclusions.map(Discovery.canonical)
        let saved = approvals
        // A linked checkout can still reach shared refs when another checkout is unavailable.
        let preferred = defaultPath
        let paths = [preferred] + trees.map(\.path).filter { $0 != preferred }
        for path in paths {
            guard let previous = saved[path], !Discovery.isExcluded(path, from: excluded),
                !Discovery.isExcluded(previous.common, from: excluded),
                (try? previous.verify()) != nil
            else { continue }
            let location = try await Self.resolve(path, exclusions: excluded)
            guard location.common == id else { throw BranchyError("The Git directory changed. Reopen the repository.") }
            return try await Self.inspect(location, exclusions: excluded, approvals: saved)
        }
        throw BranchyError("No trusted worktree is available. Check exclusions or reopen the repository.")
    }

    private static func resolve(_ path: String, exclusions: [String]) async throws -> GitDirectories {
        guard !Discovery.isExcluded(Discovery.canonical(path), from: exclusions) else {
            throw BranchyError("Excluded in Settings")
        }
        let location = try await GitDirectories(path)
        guard !Discovery.isExcluded(location.common, from: exclusions) else {
            throw BranchyError("Git metadata is excluded in Settings.")
        }
        return location
    }

    private static func inspect(
        _ location: GitDirectories, exclusions: [String], approvals: [String: CheckoutIdentity] = [:]
    ) async throws -> Self {
        let path = location.path
        async let listed = Git.run(["worktree", "list", "--porcelain", "-z"], at: path)
        async let refs = Git.run(
            [
                "for-each-ref", "--sort=-committerdate",
                "--format=%(refname)%09%(upstream:short)%09%(symref)%09%(objectname)%09%(upstream:remotename)%09%(upstream:remoteref)",
                "refs/heads", "refs/remotes",
            ], at: path)
        async let remotes = Git.run(["remote"], at: path)
        let trees = Checkout.parse(try await listed)
        guard !trees.isEmpty else { throw BranchyError("Git returned no worktrees.") }
        let inspected = await trees.concurrentMap(limit: 4) { tree in
            await tree.inspecting(in: location, excluding: exclusions, approved: approvals[tree.path])
        }
        return try await Self(
            id: location.common, trees: inspected, refs: BranchRef.parse(refs),
            remotes: remotes.split(separator: "\n").map(String.init))
    }
}

extension Array where Element: Sendable {
    func concurrentMap<T: Sendable>(limit: Int, transform: @escaping @Sendable (Element) async -> T) async -> [T] {
        await withTaskGroup(of: (Int, T).self) { group in
            var values: [(Int, T)] = []
            for (index, element) in enumerated() {
                if index >= limit, let value = await group.next() { values.append(value) }
                if Task.isCancelled { break }
                group.addTask { (index, await transform(element)) }
            }
            for await value in group { values.append(value) }
            return values.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }
}
