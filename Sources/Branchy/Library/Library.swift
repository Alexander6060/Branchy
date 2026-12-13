import SwiftUI

enum WorkspacePage: String, CaseIterable, Identifiable {
    case history = "History"
    case changes = "Changes"
    case branches = "Branches"
    case tools = "Repository"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .history: "clock.arrow.circlepath"
        case .changes: "doc.text"
        case .branches: "arrow.triangle.branch"
        case .tools: "archivebox"
        }
    }
}

enum Presentation: Identifiable {
    case discover, clone, initialize, jump, reconnect
    case trust(String)
    case action(RepoAction)
    var id: String {
        switch self {
        case .discover: "discover"
        case .clone: "clone"
        case .initialize: "initialize"
        case .jump: "jump"
        case .reconnect: "reconnect"
        case .trust(let path): "trust-" + path
        case .action(let action): action.id.uuidString
        }
    }
}

enum RefreshScope: Equatable {
    case selected
    case containing(String)
    case all
    case projects(Set<String>)

    func includes(_ repository: Repository, selection: String) -> Bool {
        switch self {
        case .selected: repository.trees.contains { $0.path == selection }
        case .containing(let path): repository.trees.contains { $0.path == path }
        case .all: true
        case .projects(let ids): ids.contains(repository.id)
        }
    }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var repositories: [Repository] = [] {
        didSet {
            orderedCache = nil
            monitor?.watch(repositories, excluding: exclusions)
        }
    }
    @Published var selection = UserDefaults.standard.string(forKey: "selection") ?? "" {
        didSet { UserDefaults.standard.set(selection, forKey: "selection") }
    }
    @Published var exclusions = UserDefaults.standard.stringArray(forKey: "exclusions") ?? [] {
        didSet {
            UserDefaults.standard.set(exclusions, forKey: "exclusions")
            CheckoutAccess.shared.sync(repositories, excluding: exclusions)
            monitor?.watch(repositories, excluding: exclusions)
            needsFullRefresh = true
            refresh(.all)
        }
    }
    @Published var pinned = UserDefaults.standard.stringArray(forKey: "pinned") ?? [] {
        didSet {
            orderedCache = nil
            UserDefaults.standard.set(pinned, forKey: "pinned")
        }
    }
    @Published var page: WorkspacePage = .history
    @Published var focus: String?
    @Published var blockingDialog = false
    @Published var sheet: Presentation?
    @Published var failure: String?
    @Published var message = ""
    @Published var revision = 0
    @Published var working = false
    @Published var loading = false
    @Published var missing: [String] = []
    @Published var lastRefresh: Date?
    private var monitor: RepositoryMonitor?
    private var needsFullRefresh = false
    private var generation = 0
    private var toast: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?

    init(restore: Bool = false) {
        guard restore else { return }
        CheckoutAccess.shared.sync([], excluding: exclusions)
        let roots = UserDefaults.standard.stringArray(forKey: "roots") ?? []
        guard !roots.isEmpty else { return }
        loading = true
        Task {
            let results = await restoreRoots(roots, approvals: savedIdentities, excluding: exclusions)
            let opened = merge(results, for: roots, into: [])
            missing = opened.failures.map(\.path)
            if tree == nil, let first = opened.preferred { select(first) }
            finishOpening()
        }
    }

    private func invalidateRefresh() {
        generation += 1
        if refreshTask != nil { monitor?.rescan() }
        refreshTask?.cancel()
        refreshTask = nil
    }
    var current: Repository? { repositories.first { $0.trees.contains { $0.path == selection } } }
    var tree: Checkout? { current?.trees.first { $0.path == selection } }
    private var orderedCache: [Repository]?
    var ordered: [Repository] {
        if let orderedCache { return orderedCache }
        let pins = Set(pinned)
        var entries = repositories.map { (repo: $0, pinned: pins.contains($0.id), name: $0.name) }
        entries.sort { a, b in
            if a.pinned != b.pinned { return a.pinned }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        let result = entries.map { $0.repo }
        orderedCache = result
        return result
    }

    func save() {
        CheckoutAccess.shared.sync(repositories, excluding: exclusions)
        let roots = repositories.map(\.defaultPath) + missing
        let saved = missing.isEmpty ? [:] : savedIdentities
        let offline = Set(missing.compactMap { saved[$0]?.common })
        var approvals = saved.filter { offline.contains($0.value.common) }
        for repo in repositories { approvals.merge(repo.approvals) { _, latest in latest } }
        UserDefaults.standard.set(try? JSONEncoder().encode(approvals), forKey: "rootIdentities")
        UserDefaults.standard.set(roots, forKey: "roots")
    }

    private var savedIdentities: [String: CheckoutIdentity] {
        guard let data = UserDefaults.standard.data(forKey: "rootIdentities") else { return [:] }
        return (try? JSONDecoder().decode([String: CheckoutIdentity].self, from: data)) ?? [:]
    }

    func select(_ path: String, page: WorkspacePage = .history, ref: String? = nil) {
        if self.page != page { self.page = page }
        if focus != ref { focus = ref }
        if selection != path { selection = path }
    }

    func forget(_ repo: Repository) {
        invalidateRefresh()
        repositories.removeAll { $0.id == repo.id }
        pinned.removeAll { $0 == repo.id }
        if tree == nil { select(ordered.first?.defaultPath ?? "") }
        save()
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Trust and Open"
        panel.message = "Choose trusted Git repositories. Local Git settings and hooks may run commands."
        if panel.runModal() == .OK { add(panel.urls.map(\.path)) }
    }

    func add(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        guard !loading, !working else {
            failure = "Wait for the current operation before opening another repository."
            return
        }
        loading = true
        invalidateRefresh()
        Task {
            let results = await Repository.open(paths, exclusions: exclusions)
            let opened = merge(results, for: paths, into: repositories)
            if let first = opened.preferred { select(first) }
            if !opened.failures.isEmpty {
                failure = opened.failures.prefix(5).map { "\($0.path)\n\($0.error.localizedDescription)" }
                    .joined(separator: "\n\n")
            }
            finishOpening()
        }
    }

    private func restoreRoots(_ roots: [String], approvals: [String: CheckoutIdentity], excluding excluded: [String])
        async -> [Result<Repository, Error>]
    {
        // A linked checkout shares its saved root's common Git directory.
        guard roots.count > 1, let common = approvals[selection]?.common,
            let index = roots.firstIndex(where: { approvals[$0]?.common == common })
        else { return await Repository.open(roots, exclusions: excluded, approvals: approvals) }

        var rest = roots
        let first = rest.remove(at: index)
        let priority = await Repository.open([first], exclusions: excluded, approvals: approvals)
        if case .success(let repo) = priority.first, exclusions == excluded,
            repo.trees.contains(where: { $0.path == selection })
        {
            CheckoutAccess.shared.sync([repo], excluding: excluded)
            repositories = [repo]
        }
        var results = await Repository.open(rest, exclusions: excluded, approvals: approvals)
        results.insert(contentsOf: priority, at: index)
        return results
    }

    private func merge(_ results: [Result<Repository, Error>], for paths: [String], into existing: [Repository])
        -> (preferred: String?, failures: [(path: String, error: Error)])
    {
        var projects = existing
        var indices = Dictionary(uniqueKeysWithValues: projects.indices.map { (projects[$0].id, $0) })
        var preferred: String?
        var failures = [(String, Error)]()
        var offline = missing
        for (path, result) in zip(paths, results) {
            switch result {
            case .success(let repo):
                if let index = indices[repo.id] {
                    projects[index] = repo
                } else {
                    indices[repo.id] = projects.count
                    projects.append(repo)
                }
                offline.removeAll { $0 == path }
                if preferred == nil {
                    let canonical = Discovery.canonical(path)
                    preferred = repo.trees.first { $0.path == canonical }?.path ?? repo.defaultPath
                }
            case .failure(let error):
                failures.append((path, error))
            }
        }
        if preferred != nil {
            repositories = projects
            lastRefresh = Date()
        }
        if missing != offline { missing = offline }
        return (preferred, failures)
    }

    private func finishOpening() {
        loading = false
        save()
        if needsFullRefresh { refresh(.all) }
    }

    func refreshPeriodically(every seconds: Int) async {
        guard seconds > 0 else { return }
        let monitor = RepositoryMonitor()
        self.monitor = monitor
        if !repositories.isEmpty {
            monitor.watch(repositories, excluding: exclusions)
            monitor.rescan()
        }
        defer { if self.monitor === monitor { self.monitor = nil } }
        while !Task.isCancelled {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard !loading, !working, refreshTask == nil else { continue }
            refresh(monitor.takeChanges(), force: false)
        }
    }

    func refresh(_ requested: RefreshScope = .selected, force: Bool = true) {
        guard !loading, !working, force || refreshTask == nil else { return }
        // Exclusions can change during a write or an open. Keep this pending until a full scan finishes.
        let scope: RefreshScope = needsFullRefresh ? .all : requested
        let indices = repositories.indices.filter { scope.includes(repositories[$0], selection: selection) }
        guard !indices.isEmpty else { return }
        invalidateRefresh()
        let ticket = generation
        let excluded = exclusions
        let targets = indices.map { repositories[$0] }
        refreshTask = Task {
            defer { if ticket == generation { refreshTask = nil } }
            let results = await targets.concurrentMap(limit: 3) { repo -> Result<Repository?, Error> in
                do {
                    let fresh = try await repo.reloaded(exclusions: excluded)
                    return .success(fresh == repo ? nil : fresh)
                } catch { return .failure(error) }
            }
            guard ticket == generation, !Task.isCancelled else { return }
            var projects = repositories
            var changed = false
            var saveRoots = false
            for (index, result) in zip(indices, results) {
                let previous = repositories[index]
                let next: Repository
                switch result {
                case .success(let fresh):
                    if previous.trees.contains(where: { $0.path == selection }) {
                        if fresh != nil || force || page == .changes || page == .tools { revision += 1 }
                        if let fresh, !fresh.trees.contains(where: { $0.path == selection }) {
                            select(fresh.defaultPath)
                        }
                    }
                    guard let fresh else { continue }
                    next = fresh
                case .failure(let error):
                    var offline = previous
                    for i in offline.trees.indices {
                        offline.trees[i].unavailable =
                            "Cannot access this repository. Reconnect the disk or reopen its folder."
                    }
                    if force && scope == .selected { failure = error.localizedDescription }
                    guard offline != previous else { continue }
                    next = offline
                }
                projects[index] = next
                changed = true
                if previous.defaultPath != next.defaultPath || previous.approvals != next.approvals { saveRoots = true }
            }
            needsFullRefresh = false
            if changed { repositories = projects }
            lastRefresh = Date()
            if saveRoots { save() }
        }
    }

    func notify(_ text: String) {
        toast?.cancel()
        message = text
        toast = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { message = "" }
        }
    }

    func pull(_ repo: Repository, into tree: Checkout) {
        guard tree.ready, !tree.detached,
            let ref = repo.localBranch(tree.branch),
            !ref.upstreamRemote.isEmpty, ref.upstreamRef.hasPrefix("refs/heads/")
        else {
            failure = "Configure an upstream branch before pulling."
            return
        }
        var action = RepoAction(.pull, tree, source: ref.upstreamRef, remote: ref.upstreamRemote)
        action.bind(ref)
        perform(action)
    }

    func push(_ repo: Repository, from tree: Checkout, branch: String? = nil) {
        guard tree.unavailable == nil else {
            failure = "This worktree is unavailable."
            return
        }
        guard let ref = repo.localBranch(branch ?? tree.branch) else {
            failure = "Create a commit on a branch before pushing."
            return
        }
        guard let first = repo.remotes.first else {
            failure = "Add a remote before pushing."
            return
        }
        let tracked = repo.remotes.contains(ref.upstreamRemote) && ref.upstreamRef.hasPrefix("refs/heads/")
        var action = RepoAction(
            tracked ? .push : .publish, tree, source: ref.name,
            remote: tracked ? ref.upstreamRemote : (repo.remotes.contains("origin") ? "origin" : first))
        action.name = tracked ? String(ref.upstreamRef.dropFirst("refs/heads/".count)) : ref.name
        action.bind(ref)
        if !tracked && (repo.remotes.count > 1 || !ref.upstream.isEmpty) {
            sheet = .action(action)
        } else {
            perform(action, directPush: true)
        }
    }

    private func beginOperation(_ progress: String) -> Bool {
        guard !working, !loading else {
            failure = "Wait for the current operation and try again."
            return false
        }
        toast?.cancel()
        working = true
        message = progress
        invalidateRefresh()
        return true
    }

    func perform(_ cleanup: DetachedCleanup) {
        guard let first = cleanup.candidates.first, beginOperation("Deleting clean detached worktrees…") else { return }
        Task {
            let report = await cleanup.execute()
            working = false
            refresh(.containing(first.path))
            let summary = "Deleted \(report.removed) detached worktree\(report.removed == 1 ? "" : "s")."
            notify(summary)
            if !report.failures.isEmpty {
                failure = summary + " Couldn’t remove these folders.\n\n" + report.failures.joined(separator: "\n\n")
            }
        }
    }

    func perform(_ action: RepoAction, directPush: Bool = false) {
        guard beginOperation(action.progress) else { return }
        Task {
            var destination: String?
            defer {
                working = false
                if let destination {
                    add([destination])
                } else {
                    refresh(.containing(action.tree.path))
                }
            }
            do {
                var action = action
                if directPush {
                    action.reviewedPush = try await action.automaticPushDestination()
                    guard action.reviewedPush != nil else {
                        guard sheet == nil, !blockingDialog else {
                            notify("Push needs a destination. Finish this dialog, then push again.")
                            return
                        }
                        message = ""
                        sheet = .action(action)
                        return
                    }
                }
                destination = try await action.execute()
                notify(action.success)
            } catch {
                notify("\(action.kind.rawValue) failed · \(action.subject)")
                failure = error.localizedDescription
            }
        }
    }
}
