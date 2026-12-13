import SwiftUI

extension Library {
    func present(_ kind: RepoAction.Kind, _ tree: Checkout, source: String = "", object: String? = nil) {
        var action = RepoAction(kind, tree, source: source)
        action.expectedObject = object
        if kind == .branch || kind == .fromMain { action.option = true }
        if let repo = repositories.first(where: { repo in repo.trees.contains { $0.path == tree.path } }) {
            if [.rename, .delete].contains(kind) {
                action.bind(repo.localBranch(source))
            } else if [.branch, .worktree, .merge, .rebase].contains(kind) {
                action.bind(repo.refs.first { $0.id == source || (!$0.remote && $0.name == source) })
            }
            if [.pushTag, .untag].contains(kind) { action.expectedRef = "refs/tags/" + source }
            action.remote = repo.remotes.contains("origin") ? "origin" : repo.remotes.first ?? ""
        }
        sheet = .action(action)
    }

    func deleteBranch(_ ref: BranchRef, in repo: Repository, from tree: Checkout) {
        guard ref.remote else {
            present(.delete, tree, source: ref.name)
            return
        }
        guard let remote = repo.remoteName(for: ref) else {
            failure = "Refresh the remote branches and try again."
            return
        }
        var action = RepoAction(
            .deleteRemoteBranch, tree,
            source: String(ref.name.dropFirst(remote.count + 1)), remote: remote)
        action.bind(ref)
        sheet = .action(action)
    }

    func checkout(_ ref: BranchRef, in tree: Checkout) {
        var action = RepoAction(.checkout, tree, source: ref.remote ? ref.id : ref.name)
        action.bind(ref)
        if ref.remote {
            action.option = true
            action.name = String(ref.name.split(separator: "/", maxSplits: 1).last ?? "")
            sheet = .action(action)
        } else {
            perform(action)
        }
    }
}

// Native List combines a row's buttons into one accessibility element on macOS.
// These rows have independent actions and no selection, so expose each control.
struct RepositoryActionList<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) { content }
                .padding(.horizontal, 16).padding(.bottom, 12)
        }
        .background(Color.branchyCanvas)
    }
}

struct BranchList: View {
    let repo: Repository
    let tree: Checkout
    @EnvironmentObject var library: Library
    let branches: BranchSearch?
    @State private var search = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BranchySearch("Filter branches", text: $search).frame(maxWidth: 340)
                Spacer()
                Button("New Worktree…") { library.present(.worktree, tree) }
                Button("New Branch…") { library.present(.branch, tree) }.buttonStyle(BranchyButton(.primary)).disabled(
                    tree.bare)
            }.buttonStyle(BranchyButton()).padding(.horizontal, 16).frame(height: 56).background(Color.branchyPanel)
            Divider()
            if let branches {
                let matches = branches.matches(query: search)
                RepositoryActionList {
                    section("Local branches", refs: matches.filter { !$0.remote })
                    section("Remote branches", refs: matches.filter(\.remote))
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    func section(_ title: String, refs visible: [BranchRef]) -> some View {
        Text("\(title) · \(visible.count)")
            .font(.callout.weight(.semibold)).foregroundStyle(Color.branchyDetail)
            .accessibilityAddTraits(.isHeader).padding(.top, 14).padding(.bottom, 6)
        ForEach(visible) { ref in
            let owner = repo.tree(for: ref)
            HStack(spacing: 12) {
                Image(systemName: ref.remote ? "network" : "arrow.triangle.branch").foregroundStyle(
                    Color.branchyAccent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ref.name).fontWeight(.medium).textSelection(.enabled)
                    if let owner {
                        Text(owner.path).font(.caption).foregroundStyle(.secondary)
                    } else if !ref.upstream.isEmpty {
                        Text(ref.upstream).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let owner {
                    Button(owner.path == tree.path ? "View History" : "Open Worktree") {
                        library.select(owner.path)
                    }
                } else if tree.ready {
                    Button(ref.remote ? "Check Out…" : "Check Out") { library.checkout(ref, in: tree) }
                }
                if owner == nil {
                    Button {
                        library.deleteBranch(ref, in: repo, from: tree)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(BranchyButton(.destructive))
                    .accessibilityLabel("Delete \(ref.remote ? "remote" : "local") branch \(ref.name)")
                    .help(ref.remote ? "Delete remote branch…" : "Delete local branch…")
                    .disabled(library.working || library.loading || (ref.remote && repo.remoteName(for: ref) == nil))
                }
                ActionMenu {
                    RefActions(repo: repo, tree: tree, ref: ref)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }.fixedSize().accessibilityLabel(
                    "Actions for \(ref.name)")
            }.buttonStyle(BranchyButton()).controlSize(.small)
                .padding(.vertical, 9)
                .contentShape(Rectangle())
                .contextMenu { RefActions(repo: repo, tree: tree, ref: ref) }
            Divider()
        }
    }
}

struct RefActions: View {
    let repo: Repository
    let tree: Checkout
    let ref: BranchRef
    var reveal: (() -> Void)?
    @EnvironmentObject var library: Library
    var body: some View {
        let owner = repo.tree(for: ref)
        let target = ref.remote ? ref.id : ref.name
        Button("View in Graph") {
            library.select(tree.path, ref: ref.id)
            reveal?()
        }
        if let owner {
            Button("Open Existing Worktree") {
                library.select(owner.path)
                reveal?()
            }
            if owner.ready && !ref.upstream.isEmpty { Button("Pull") { library.pull(repo, into: owner) } }
        } else if tree.ready {
            Button(ref.remote ? "Check Out Here…" : "Check Out Here") { library.checkout(ref, in: tree) }
        }
        Button("New Worktree from Branch…") { library.present(.worktree, tree, source: target) }
        if !ref.remote && !repo.remotes.isEmpty {
            Button(ref.upstream.isEmpty ? "Publish Branch" : "Push") {
                library.push(repo, from: owner ?? tree, branch: ref.name)
            }
        }
        if tree.ready && !tree.detached && owner?.path != tree.path {
            Divider()
            Button("Merge into \(tree.branch)…") { library.present(.merge, tree, source: ref.id) }
            Button("Rebase \(tree.branch) onto This…") { library.present(.rebase, tree, source: ref.id) }
        }
        Divider()
        if !ref.remote {
            Button("Rename…") { library.present(.rename, owner ?? tree, source: ref.name) }
            if owner == nil {
                Button("Delete Local Branch…", role: .destructive) {
                    library.deleteBranch(ref, in: repo, from: tree)
                }
            }
        } else if repo.remoteName(for: ref) != nil {
            Button("Delete Remote Branch…", role: .destructive) {
                library.deleteBranch(ref, in: repo, from: tree)
            }
        }
    }
}

struct WorktreeActions: View {
    let repo: Repository
    let tree: Checkout
    @EnvironmentObject var library: Library
    var body: some View {
        Button("Open in Branchy") { library.select(tree.path) }
        if tree.ready {
            FolderActions(path: tree.path)
            Divider()
            Button("Create Branch…") { library.present(.branch, tree) }
            Button("Stash Changes…") { library.present(.stash, tree) }
            if repo.trees.first?.path != tree.path {
                Divider()
                Button(tree.locked ? "Unlock Worktree" : "Lock Worktree") {
                    library.perform(RepoAction(tree.locked ? .unlock : .lock, tree))
                }.disabled(library.working)
                if !tree.locked {
                    Button("Move Worktree…") { library.present(.move, tree) }
                    Button("Remove Worktree…", role: .destructive) { library.present(.remove, tree) }.disabled(
                        tree.worktreeRemovalBlock != nil || library.working || library.loading
                    )
                    .help(tree.worktreeRemovalBlock ?? "Remove this worktree folder after review")
                }
            }
        }
    }
}

struct FolderActions: View {
    let path: String
    @EnvironmentObject var library: Library
    @AppStorage("editor") var editor = ""
    @AppStorage("terminal") var terminal = "com.apple.Terminal"
    var body: some View {
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
        Button("Open in Editor") { open(editor) }
        Button("Open in Terminal") { open(terminal) }
        Button("Copy Path") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(path, forType: .string)
        }
    }

    func open(_ bundle: String) {
        let workspace = NSWorkspace.shared
        guard let app = workspace.urlForApplication(withBundleIdentifier: bundle) else {
            library.failure = "Choose your editor and terminal in Branchy Settings."
            return
        }
        workspace.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: .init()) { _, error in
            if let error { Task { @MainActor in library.failure = error.localizedDescription } }
        }
    }
}
