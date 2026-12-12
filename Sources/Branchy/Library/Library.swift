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

@MainActor
final class Library: ObservableObject {
    @Published private(set) var repositories: [Repository] = []
    @Published var selection = UserDefaults.standard.string(forKey: "selection") ?? "" {
        didSet { UserDefaults.standard.set(selection, forKey: "selection") }
    }
    @Published var exclusions = UserDefaults.standard.stringArray(forKey: "exclusions") ?? [] {
        didSet {
            UserDefaults.standard.set(exclusions, forKey: "exclusions")
            CheckoutAccess.shared.sync(repositories, excluding: exclusions)
            refresh(all: true)
        }
    }
    @Published var pinned = UserDefaults.standard.stringArray(forKey: "pinned") ?? [] {
        didSet { UserDefaults.standard.set(pinned, forKey: "pinned") }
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
    private var started = false
    private var generation = 0
    private var toast: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private func invalidateRefresh() {
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
    }
    var current: Repository? { repositories.first { $0.trees.contains { $0.path == selection } } }
    var tree: Checkout? { current?.trees.first { $0.path == selection } }
    var ordered: [Repository] {
        repositories.sorted { a, b in
            let aPinned = pinned.contains(a.id)
            let bPinned = pinned.contains(b.id)
            return aPinned == bPinned ? a.name.localizedStandardCompare(b.name) == .orderedAscending : aPinned
        }
    }

    func start() {
        guard !started else { return }
        CheckoutAccess.shared.sync([], excluding: exclusions)
        started = true
        let roots = UserDefaults.standard.stringArray(forKey: "roots") ?? []
        if !roots.isEmpty { add(roots, selecting: selection, startup: true) }
    }

    func save() {
        CheckoutAccess.shared.sync(repositories, excluding: exclusions)
        let roots = repositories.map(\.defaultPath) + missing
        let saved = savedIdentities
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
        self.page = page
        focus = ref
        selection = path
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

    func add(_ paths: [String], selecting: String? = nil, startup: Bool = false) {
        guard !paths.isEmpty else { return }
        guard !loading, !working else {
            failure = "Wait for the current operation before opening another repository."
            return
        }
        loading = true
        invalidateRefresh()
        let excluded = exclusions
        let approvals = startup ? savedIdentities : nil
        Task {
            let results = await Repository.open(paths, exclusions: excluded, approvals: approvals)
            var errors = [String]()
            var preferred: String?
            for (path, result) in zip(paths, results) {
                switch result {
                case .success(let repo):
                    update(repo)
                    missing.removeAll { $0 == path }
                    let canonical = Discovery.canonical(path)
                    if preferred == nil {
                        preferred = repo.trees.first { $0.path == canonical }?.path ?? repo.defaultPath
                    }
                case .failure(let error):
                    if startup && !missing.contains(path) { missing.append(path) }
                    errors.append("\(path)\n\(error.localizedDescription)")
                }
            }
            if let selecting, repositories.contains(where: { $0.trees.contains { $0.path == selecting } }) {
                select(selecting)
            } else if let preferred {
                select(preferred)
            }
            loading = false
            save()
            if exclusions != excluded { refresh(all: true) }
            if !errors.isEmpty && !startup { failure = errors.prefix(5).joined(separator: "\n\n") }
        }
    }

    private func update(_ repo: Repository) {
        if let index = repositories.firstIndex(where: { $0.id == repo.id }) {
            if repositories[index] != repo { repositories[index] = repo }
        } else {
            repositories.append(repo)
        }
        lastRefresh = Date()
    }

    func refresh(force: Bool = true, all: Bool = false) {
        guard !loading, !working else { return }
        let targets = all ? repositories : [current].compactMap { $0 }
        guard !targets.isEmpty, force || refreshTask == nil else { return }
        invalidateRefresh()
        let ticket = generation
        let excluded = exclusions
        refreshTask = Task {
            defer { if ticket == generation { refreshTask = nil } }
            let results = await targets.concurrentMap(limit: 3) { repo -> Result<Repository, Error> in
                do { return .success(try await repo.reloaded(exclusions: excluded)) } catch {
                    return .failure(error)
                }
            }
            guard ticket == generation, !Task.isCancelled else { return }
            for (previous, result) in zip(targets, results) {
                switch result {
                case .success(let repo) where previous.id == repo.id:
                    if previous.id == current?.id && (previous != repo || force || page == .changes || page == .tools) {
                        revision += 1
                    }
                    update(repo)
                    if previous.trees.contains(where: { $0.path == selection }) && tree == nil {
                        select(repo.defaultPath)
                    }
                default:
                    var offline = previous
                    for i in offline.trees.indices {
                        offline.trees[i].unavailable =
                            "Cannot access this repository. Reconnect the disk or reopen its folder."
                    }
                    update(offline)
                    if force && !all, case .failure(let error) = result { failure = error.localizedDescription }
                }
            }
            save()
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
            let ref = repo.branches.first(where: { $0.name == tree.branch }),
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
        guard let ref = repo.branches.first(where: { $0.name == (branch ?? tree.branch) }) else {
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
        guard !cleanup.candidates.isEmpty, beginOperation("Deleting clean detached worktrees…") else { return }
        Task {
            let report = await cleanup.execute()
            working = false
            refresh(all: true)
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
            do {
                var action = action
                if directPush {
                    action.reviewedPush = try await action.automaticPushDestination()
                    guard action.reviewedPush != nil else {
                        working = false
                        guard sheet == nil, !blockingDialog else {
                            notify("Push needs a destination. Finish this dialog, then push again.")
                            return
                        }
                        message = ""
                        sheet = .action(action)
                        return
                    }
                }
                let destination = try await action.execute()
                working = false
                if let destination { add([destination], selecting: destination) } else { refresh(all: true) }
                notify(action.success)
            } catch {
                working = false
                notify("\(action.kind.rawValue) failed · \(action.subject)")
                failure = error.localizedDescription
                refresh(all: true)
            }
        }
    }
}
