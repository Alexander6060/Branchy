import SwiftUI

struct Workspace: View {
    @EnvironmentObject var library: Library
    @Binding var quickActions: Bool
    @State private var choosingBranch = false
    @State private var branchSearch: BranchSearch?
    @AppStorage("hideSidebar") private var hideSidebar = false

    var body: some View {
        Group {
            if library.repositories.isEmpty {
                Welcome()
            } else {
                HSplitView {
                    if !hideSidebar {
                        Sidebar(quickActions: $quickActions).frame(
                            minWidth: 252, idealWidth: 262, maxWidth: 364, maxHeight: .infinity)
                    }
                    if let repo = library.current, let tree = library.tree {
                        VStack(spacing: 0) {
                            WorkspaceHeader(
                                repo: repo, tree: tree, hideSidebar: $hideSidebar, choosingBranch: $choosingBranch)
                            detail(repo, tree).id(library.page == .history ? repo.id : tree.path)
                                .disabled(choosingBranch).accessibilityHidden(choosingBranch)
                                .opacity(choosingBranch ? 0 : 1)
                                .overlay {
                                    if choosingBranch {
                                        withBranches(repo) { branches in
                                            CheckoutList(
                                                repo: repo, tree: tree, branches: branches, open: $choosingBranch)
                                        }
                                    }
                                }
                        }
                        .frame(minWidth: 680, maxWidth: .infinity, maxHeight: .infinity).layoutPriority(1)
                        .navigationTitle(repo.name + " – " + tree.label)
                    } else {
                        BranchyEmpty("Select a worktree", systemImage: "arrow.triangle.branch")
                    }
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Color.branchyCanvas)
        .frame(minWidth: 1010, minHeight: 600)
        .onChange(of: quickActions) { if quickActions { choosingBranch = false } }
        .onChange(of: library.focus) { choosingBranch = false }
        .onChange(of: library.selection) { choosingBranch = false }
        .onChange(of: library.page) { choosingBranch = false }
        .onChange(of: library.tree?.branch) { choosingBranch = false }
        .onChange(of: library.tree?.ready) { choosingBranch = false }
        .onChange(of: library.sheet?.id) { choosingBranch = false }
        .branchyDialog(item: $library.sheet) { item in
            switch item {
            case .discover: DiscoveryView()
            case .initialize: CreateRepository(cloning: false)
            case .clone: CreateRepository(cloning: true)
            case .jump: JumpView()
            case .reconnect: ReconnectView()
            case .trust(let path):
                BranchyConfirmation(
                    title: "Trust and open this repository?",
                    message: path + "\n\nGit configuration and hooks in this repository may run commands.",
                    action: "Trust and Open", destructive: false,
                    cancel: { library.sheet = nil },
                    confirm: {
                        library.sheet = nil
                        library.add([path])
                    })
            case .action(let action): ActionSheet(action: action)
            }
        }
        .branchyDialog(
            isPresented: Binding(
                get: { library.failure != nil }, set: { if !$0 { library.failure = nil } }
            )
        ) {
            BranchyNotice(title: "Branchy", message: library.failure ?? "")
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL {
                    DispatchQueue.main.async {
                        guard !library.blockingDialog else { return }
                        library.sheet = .trust(url.path)
                    }
                }
            }
            return true
        }
    }

    @ViewBuilder
    private func withBranches<Content: View>(_ repo: Repository, @ViewBuilder content: (BranchSearch?) -> Content)
        -> some View
    {
        // Keep the search field mounted while a refresh replaces the branch list.
        let current = branchSearch?.refs == repo.refs
        content(current ? branchSearch : nil)
            .task(id: repo.refs) {
                guard !current else { return }
                let index = await BranchSearch(repo.refs)
                if !Task.isCancelled { branchSearch = index }
            }
    }

    @ViewBuilder
    func detail(_ repo: Repository, _ tree: Checkout) -> some View {
        VStack(spacing: 0) {
            if let reason = tree.unavailable {
                BranchyEmpty(
                    "Worktree unavailable", systemImage: "externaldrive.badge.exclamationmark",
                    description: reason)
                Button("Refresh") { library.refresh() }.padding()
            } else {
                if let operation = tree.operation, library.page != .changes {
                    HStack {
                        Label("\(operation.capitalized) in progress", systemImage: "exclamationmark.triangle.fill")
                        Spacer()
                        Button("Resolve in Changes") { library.page = .changes }
                    }.padding(10).background(.orange.opacity(0.12))
                }
                Group {
                    switch library.page {
                    case .history:
                        HistoryView(
                            target: .init(
                                path: tree.path, branch: tree.branch, revision: library.revision, focus: library.focus)
                        ) { library.refresh() }
                    case .changes:
                        if tree.bare {
                            BranchyEmpty(
                                "Bare repository", systemImage: "archivebox",
                                description: "Create a worktree to edit files.")
                        } else {
                            ChangesView(path: tree.path, branch: tree.branch, revision: library.revision) {
                                library.refresh()
                            }
                        }
                    case .branches:
                        withBranches(repo) { branches in
                            BranchList(repo: repo, tree: tree, branches: branches)
                        }
                    case .tools: RepositoryTools(repo: repo, tree: tree)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            HStack(spacing: 12) {
                if library.working || library.loading { ProgressView().controlSize(.small) }
                if !library.message.isEmpty {
                    Text(library.message).foregroundStyle(Color.branchyAccent)
                } else if tree.ready {
                    Label(
                        tree.changes == 0 ? "Working tree clean" : "\(tree.changes) changed",
                        systemImage: tree.changes == 0 ? "checkmark.circle" : "pencil.circle")
                }
                Text((tree.path as NSString).abbreviatingWithTildeInPath).truncationMode(.middle).help(tree.path)
                Spacer()
                if tree.ahead + tree.behind > 0 { Text("↑\(tree.ahead)  ↓\(tree.behind)").monospacedDigit() }
                if let date = library.lastRefresh { Text("Updated \(date, style: .time)").monospacedDigit() }
                Button {
                    library.refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }.buttonStyle(.plain).help("Refresh (⌘R)")
            }.font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                .foregroundStyle(Color.branchyDetail).padding(.horizontal, 16).frame(height: 33)
                .background(Color.branchyPanel)
        }.background(Color.branchyCanvas)
    }
}

private struct WorkspaceHeader: View {
    let repo: Repository
    let tree: Checkout
    @Binding var hideSidebar: Bool
    @Binding var choosingBranch: Bool
    @EnvironmentObject var library: Library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selector

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                if geometry.size.width < 820 {
                    toolbar.labelStyle(.iconOnly)
                } else {
                    toolbar.labelStyle(.titleAndIcon)
                }
            }
            .frame(height: 53)
            HStack(spacing: 20) {
                ForEach(WorkspacePage.allCases) { page in
                    let current = page == library.page
                    Button {
                        choosingBranch = false
                        library.page = page
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: page.icon).font(.system(size: 12, weight: .medium))
                            Text(page.rawValue).font(.system(size: 13, weight: .semibold))
                            if page == .changes && tree.changes > 0 {
                                Text("\(tree.changes)").font(.caption.weight(.semibold)).monospacedDigit()
                                    .padding(.horizontal, 5).padding(.vertical, 1).background(
                                        .quaternary, in: Capsule())
                            }
                        }
                        .foregroundStyle(current ? Color.branchyAccent : Color.branchyDetail)
                        .padding(.horizontal, 4).frame(height: 36)
                        .overlay(alignment: .bottom) {
                            if current {
                                Capsule().fill(Color.branchyAccent).frame(height: 2)
                                    .matchedGeometryEffect(id: "tab", in: selector)
                                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: library.page)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(current ? .isSelected : [])
                }
                Spacer()
            }.padding(.horizontal, 18)
                .background(alignment: .bottom) { Divider() }
        }.background(Color.branchyCanvas)
    }

    private var toolbar: some View {
        HStack(spacing: 9) {
            Button {
                hideSidebar.toggle()
            } label: {
                Image(systemName: "sidebar.left")
            }
            .buttonStyle(BranchyButton(.plain)).accessibilityLabel(hideSidebar ? "Show Sidebar" : "Hide Sidebar")
            .keyboardShortcut("s", modifiers: [.command, .control])
            Text(repo.name).font(.system(size: 16, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                .frame(minWidth: 44, alignment: .leading).help(repo.name)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Button {
                choosingBranch.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.triangle.branch")
                    Text(tree.label).lineLimit(1).truncationMode(.middle)
                    Image(systemName: choosingBranch ? "chevron.up" : "chevron.down").font(
                        .system(size: 10, weight: .bold))
                }.font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.branchyAccent)
                    .lineLimit(1).padding(.horizontal, 7).frame(height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).modifier(HoverRow(selected: choosingBranch))
                .help("Check out a branch in this worktree").accessibilityLabel("Check out branch, \(tree.label)")
                .disabled(!tree.ready || library.working || library.loading)
                .layoutPriority(1)
            Spacer(minLength: 4)
            Button {
                library.present(.fromMain, tree)
            } label: {
                Label("New from origin/main", systemImage: "plus").labelStyle(.titleAndIcon)
            }
            .buttonStyle(BranchyButton())
            .foregroundStyle(Color.branchyAccent)
            .fixedSize()
            .help(
                repo.remotes.contains("origin")
                    ? "Fetch origin/main and create a new branch" : "Add an origin remote first"
            )
            .disabled(!tree.ready || !repo.remotes.contains("origin") || library.working || library.loading)
            HStack(spacing: 4) {
                Button {
                    library.perform(RepoAction(.fetch, tree))
                } label: {
                    Label("Fetch", systemImage: "arrow.triangle.2.circlepath")
                }.disabled(repo.remotes.isEmpty || tree.unavailable != nil).help("Fetch all remotes")
                Button {
                    library.pull(repo, into: tree)
                } label: {
                    Label(tree.behind > 0 ? "Pull \(tree.behind)" : "Pull", systemImage: "arrow.down")
                }
                .help(
                    repo.tracks(tree)
                        ? "Fast-forward \(tree.label) from its upstream" : "Publish or set an upstream to pull"
                )
                .disabled(!tree.ready || !repo.tracks(tree))
                Button {
                    library.push(repo, from: tree)
                } label: {
                    Label(
                        repo.tracks(tree) ? (tree.ahead > 0 ? "Push \(tree.ahead)" : "Push") : "Publish",
                        systemImage: "arrow.up")
                }
                .buttonStyle(BranchyButton(.primary))
                .help(repo.tracks(tree) ? "Push \(tree.label)" : "Publish \(tree.label)")
                .disabled(!tree.ready || tree.detached || repo.remotes.isEmpty)
            }.buttonStyle(BranchyButton(.plain)).fixedSize()
                .disabled(library.working || library.loading)
            ActionMenu {
                Button("Create Branch…") { library.present(.branch, tree) }.disabled(!tree.ready)
                Button("New Worktree…") { library.present(.worktree, tree) }
                Divider()
                FolderActions(path: tree.path)
            } label: {
                Image(systemName: "ellipsis").font(.headline).frame(width: 24, height: 26).contentShape(Rectangle())
            }.fixedSize().accessibilityLabel("More actions")
        }
        .padding(.leading, hideSidebar ? 84 : 12).padding(.trailing, 17)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
