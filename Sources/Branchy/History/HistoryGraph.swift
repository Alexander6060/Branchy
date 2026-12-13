import Foundation

struct HistoryRef: Identifiable, Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case local = "Branches"
        case remote = "Remotes"
        case tag = "Tags"

        var prefix: String {
            switch self {
            case .local: "refs/heads/"
            case .remote: "refs/remotes/"
            case .tag: "refs/tags/"
            }
        }
        var icon: String {
            switch self {
            case .local: "arrow.triangle.branch"
            case .remote: "cloud"
            case .tag: "tag"
            }
        }
    }

    let kind: Kind
    let name: String
    let target: String
    var id: String { kind.prefix + name }
}

struct HistoryTips: Sendable {
    var head: String?
    var shallow = false
    var bare = false
    var refs = [HistoryRef]()
    var trees = [Checkout]()

    var startPoints: [String] {
        var ids = Set<String>()
        return ([head].compactMap { $0 } + trees.map(\.head) + refs.map(\.target))
            .filter { !$0.isEmpty && $0.contains(where: { $0 != "0" }) && ids.insert($0).inserted }
    }

    static func resolve(_ ref: String, at path: String) async throws -> String {
        try await Git.line(["rev-parse", "--verify", "--end-of-options", ref + "^{commit}"], at: path)
    }

    static func read(at path: String) async throws -> Self {
        // --revs-only omits an unborn HEAD while still returning both repository flags.
        async let properties = Git.run(
            [
                "rev-parse", "--is-shallow-repository", "--is-bare-repository", "--revs-only", "--end-of-options",
                "HEAD^{commit}",
            ],
            at: path)
        async let trees = Git.run(["worktree", "list", "--porcelain", "-z"], at: path)
        let fields = "%(refname)%09%(objecttype)%09%(objectname)%09%(*objecttype)%09%(*objectname)%09%(symref)"
        let raw = try await Git.run(
            ["for-each-ref", "--format=" + fields, "refs/heads", "refs/remotes", "refs/tags"], at: path)
        var refs = [HistoryRef]()
        for line in raw.gitFields("\n", omittingEmpty: true) {
            let parts = line.gitFields("\t")
            guard parts.count == 6, parts[5].isEmpty,
                let kind = HistoryRef.Kind.allCases.first(where: { parts[0].hasPrefix($0.prefix) })
            else { continue }
            let id: String
            if parts[1] == "commit" {
                id = String(parts[2])
            } else if parts[3] == "commit" {
                id = String(parts[4])
            } else if parts[3] == "tag", let peeled = try? await resolve(String(parts[0]), at: path) {
                id = peeled
            } else {
                continue  // Git tags can also point at blobs and trees.
            }
            refs.append(HistoryRef(kind: kind, name: String(parts[0].dropFirst(kind.prefix.count)), target: id))
        }
        let flags = try await properties.split(separator: "\n")
        guard flags.count >= 2 else { throw BranchyError("Git returned incomplete repository details.") }
        return try await Self(
            head: flags.count == 3 ? String(flags[2]) : nil, shallow: flags[0] == "true", bare: flags[1] == "true",
            refs: refs, trees: Checkout.parse(trees))
    }
}

struct HistoryCommit: Identifiable, Equatable, Sendable {
    let id: String
    let parents: [String]
    let author: String
    let email: String
    let date: Date
    let subject: String
    var shortID: String { String(id.prefix(7)) }

    // A separate NUL field for every value preserves tabs, quotes and unusual subjects.
    static let format = "--pretty=tformat:%H%x00%P%x00%an%x00%ae%x00%at%x00%s"
    static func parse(_ text: String) throws -> [Self] {
        let fields = text.gitFields("\0")
        guard (fields.count - 1).isMultiple(of: 6) else { throw BranchyError("Git returned an incomplete history.") }
        return stride(from: 0, to: fields.count - 1, by: 6).map { index -> Self in
            let parents = fields[index + 1].gitFields(" ", omittingEmpty: true).map { String($0) }
            let timestamp = TimeInterval(fields[index + 4]) ?? 0
            let subject = String(fields[index + 5])
            return Self(
                id: String(fields[index]), parents: parents,
                author: String(fields[index + 2]), email: String(fields[index + 3]),
                date: Date(timeIntervalSince1970: timestamp),
                subject: subject.isEmpty ? "Untitled commit" : subject)
        }
    }
}

struct HistoryFilter: Hashable, Sendable {
    var ref = ""
    var message = ""
    var author = ""
    var file = ""
    var mergesOnly = false

    var omitsCommits: Bool { !message.isEmpty || !author.isEmpty || !file.isEmpty || mergesOnly }
    var searchID: Bool { (7...64).contains(message.count) && message.allSatisfy { $0.isASCII && $0.isHexDigit } }

    func arguments(resolvedID: Bool) -> [String] {
        var args = ["--fixed-strings", "--regexp-ignore-case"]
        if !author.isEmpty { args.append("--author=" + author) }
        if !message.isEmpty && !resolvedID { args.append("--grep=" + message) }
        if mergesOnly { args.append("--merges") }
        if resolvedID { args.append("--no-walk") }
        return args
    }
}

// Preserve lane indices across page fetches. Empty slots are reused, never compacted
// through a still-open edge. Two branches that share a parent converge in its lane.
struct HistoryLayout: Sendable {
    struct Row: Equatable, Sendable {
        let lane: Int
        var incoming = false
        var through: [Int] = []
        var outgoing: [Int] = []
        var omitted = false
    }

    private(set) var pending: [String?] = []
    private(set) var width = 1

    private mutating func assign(_ id: String) -> Int {
        if let slot = pending.firstIndex(of: id) { return slot }
        if let slot = pending.firstIndex(of: nil) {
            pending[slot] = id
            return slot
        }
        pending.append(id)
        width = max(width, pending.count)
        return pending.count - 1
    }

    mutating func place(id: String, parents: [String], filtered: Bool = false) -> Row {
        guard !filtered else { return Row(lane: 0, omitted: true) }
        let incoming = pending.contains(id)
        let lane = assign(id)
        pending[lane] = nil
        var row = Row(lane: lane, incoming: incoming, through: pending.indices.filter { pending[$0] != nil })
        for (index, parent) in parents.enumerated() {
            if index == 0 && !pending.contains(parent) { pending[lane] = parent }
            row.outgoing.append(assign(parent))
        }
        while let last = pending.last, last == nil { pending.removeLast() }
        return row
    }
}

struct HistoryEntry: Identifiable, Sendable {
    let commit: HistoryCommit
    let graph: HistoryLayout.Row
    let refs: [HistoryRef]
    let worktrees: [Checkout]
    var id: String { commit.id }
}

struct HistoryGraph: Sendable {
    let id = UUID()
    var tips = HistoryTips()
    private(set) var rows = [HistoryEntry]()
    private var positions = [String: Int]()
    var layout = HistoryLayout()
    var more = false
    var filter = HistoryFilter()
    private var seeds = [String]()
    private var resolvedID = false
    static let pageSize = 400

    func index(of id: String?) -> Int? { id.flatMap { positions[$0] } }

    func entry(_ id: String?, offset: Int = 0) -> HistoryEntry? {
        guard let index = index(of: id), rows.indices.contains(index + offset) else { return nil }
        return rows[index + offset]
    }

    static func read(at path: String, filter: HistoryFilter, limit: Int = pageSize) async throws -> Self {
        let tips = try await HistoryTips.read(at: path)
        var graph = Self(tips: tips, filter: filter)
        if filter.searchID, let id = try? await HistoryTips.resolve(filter.message, at: path) {
            if !filter.ref.isEmpty {
                let scope = try await HistoryTips.resolve(filter.ref, at: path)
                guard (try? await Git.run(["merge-base", "--is-ancestor", id, scope], at: path)) != nil else {
                    return graph
                }
            }
            graph.seeds = [id]
            graph.resolvedID = true
        } else if !filter.ref.isEmpty {
            graph.seeds = [try await HistoryTips.resolve(filter.ref, at: path)]
        } else {
            graph.seeds = tips.startPoints
        }
        return try await graph.nextPage(at: path, limit: limit)
    }

    func nextPage(at path: String, limit: Int = pageSize) async throws -> Self {
        guard !seeds.isEmpty else { return self }
        var args = [
            "--literal-pathspecs", "log", "--topo-order", "--no-show-signature", "--no-notes",
            HistoryCommit.format, "-z", "--skip=\(rows.count)", "--max-count=\(limit + 1)",
        ]
        args += filter.arguments(resolvedID: resolvedID) + ["--stdin", "--"]
        if !filter.file.isEmpty { args.append(filter.file) }
        let input = Data((seeds.joined(separator: "\n") + "\n").utf8)
        let text = try await Git.run(args, at: path, input: input, environment: ["GIT_NO_LAZY_FETCH": "1"])
        let commits = try HistoryCommit.parse(text)
        try Task.checkCancellation()
        let refs = Dictionary(grouping: tips.refs, by: \.target)
        let worktrees = Dictionary(grouping: tips.trees, by: \.head)
        var result = self
        result.more = commits.count > limit
        for commit in commits.prefix(limit) {
            result.positions[commit.id] = result.rows.count
            let graph = result.layout.place(id: commit.id, parents: commit.parents, filtered: filter.omitsCommits)
            result.rows.append(
                HistoryEntry(
                    commit: commit, graph: graph,
                    refs: refs[commit.id] ?? [], worktrees: worktrees[commit.id] ?? []))
        }
        return result
    }
}
