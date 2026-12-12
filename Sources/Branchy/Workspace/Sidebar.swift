import SwiftUI

struct Sidebar: View {
    @EnvironmentObject private var library: Library
    @Binding var quickActions: Bool
    @State private var closed: Set<String> = []
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                BrandMark(size: 21, inverted: true)
                Text("Branchy").font(.system(size: 17, weight: .bold, design: .rounded)).tracking(-0.35)
                Spacer()
                Button {
                    quickActions.toggle()
                } label: {
                    Image(systemName: "menubar.rectangle").font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82)).frame(width: 28, height: 28)
                }.modifier(HoverRow()).accessibilityLabel("Quick Actions").help("Quick Actions (⌥⌘K)")
            }.padding(.horizontal, 14).frame(height: 53)
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").accessibilityHidden(true)
                TextField("", text: $query)
                    .textFieldStyle(.plain).focused($searching).accessibilityLabel("Find a worktree")
                    .overlay(alignment: .leading) {
                        if query.isEmpty {
                            Text("Find a worktree").foregroundStyle(.white.opacity(0.72)).allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                if query.isEmpty {
                    Button("⌘K") { library.sheet = .jump }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.18)))
                        .help("Jump to a worktree")
                } else {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .accessibilityLabel("Clear search")
                }
            }
            .foregroundStyle(.white.opacity(0.82)).padding(.horizontal, 10).frame(height: 33)
            .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 7))
            .overlay(
                RoundedRectangle(cornerRadius: 7).strokeBorder(searching ? Color.branchyMint : .white.opacity(0.08))
            )
            .padding(.horizontal, 14)
            HStack {
                Text("Repositories").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    library.sheet = .discover
                } label: {
                    Image(systemName: "viewfinder")
                }
                .help("Scan for repositories").accessibilityLabel("Scan for repositories")
            }.padding(.horizontal, 17).padding(.top, 22).padding(.bottom, 10).foregroundStyle(.white.opacity(0.72))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    let matches = library.ordered.compactMap { ProjectMatch($0, search: query) }
                    if matches.isEmpty {
                        Text("No matching worktrees").font(.callout).foregroundStyle(.white.opacity(0.75)).padding(8)
                    }
                    ForEach(matches) { match in project(match) }
                    ForEach(library.missing, id: \.self) { path in
                        Button {
                            library.sheet = .reconnect
                        } label: {
                            Label(
                                URL(fileURLWithPath: path).lastPathComponent,
                                systemImage: "externaldrive.badge.exclamationmark")
                        }.help(path).padding(8)
                    }
                }.padding(.horizontal, 10).padding(.bottom, 16)
            }
            Divider().overlay(.white.opacity(0.12))
            HStack {
                ActionMenu {
                    Button("Open Folder…") { library.chooseFolder() }
                    Button("Scan for Repositories…") { library.sheet = .discover }
                    Button("Clone…") { library.sheet = .clone }
                    Button("New Repository…") { library.sheet = .initialize }
                } label: {
                    Label("Add Repository", systemImage: "plus").foregroundStyle(Color.branchyMint)
                }.fixedSize()
                Spacer()
                SettingsLink { Image(systemName: "gearshape").frame(width: 24, height: 28) }
                    .accessibilityLabel("Settings").help("Settings")
            }.padding(.horizontal, 16).frame(height: 48)
        }
        .buttonStyle(.plain).foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .background(Color.branchyInk.ignoresSafeArea())
    }

    private func project(_ match: ProjectMatch) -> some View {
        let repo = match.repo
        let expanded = !closed.contains(repo.id) || !query.isEmpty
        let pinned = library.pinned.contains(repo.id)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Button {
                    if expanded { closed.insert(repo.id) } else { closed.remove(repo.id) }
                } label: {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.7)).frame(
                            width: 16, height: 26)
                }.accessibilityLabel("\(expanded ? "Collapse" : "Expand") \(repo.name)")
                Button {
                    library.select(repo.defaultPath)
                } label: {
                    HStack {
                        Image(systemName: "folder").foregroundStyle(.white.opacity(0.8))
                        Text(repo.name).lineLimit(1).font(.system(size: 14, weight: .semibold))
                        if pinned { Image(systemName: "pin.fill").font(.caption2) }
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }.help(repo.defaultPath)
                Button {
                    if let tree = repo.actionTarget(preferring: library.selection) {
                        library.present(.worktree, tree)
                    }
                } label: {
                    Image(systemName: "plus").frame(width: 22, height: 26).foregroundStyle(.white.opacity(0.8))
                }.accessibilityLabel("New worktree for \(repo.name)").help("New worktree")
            }
            .padding(.horizontal, 4).modifier(HoverRow())
            .contextMenu {
                Button(pinned ? "Unpin" : "Pin Repository") {
                    if pinned { library.pinned.removeAll { $0 == repo.id } } else { library.pinned.append(repo.id) }
                }
                Button("Forget in Branchy") { library.forget(repo) }.disabled(library.working || library.loading)
            }
            if expanded {
                SidebarWorktrees(repo: repo, groups: match.worktrees)
            }
        }
    }
}

private struct SidebarWorktrees: View {
    let repo: Repository
    let groups: WorktreeGroups
    @EnvironmentObject private var library: Library
    @State private var showDetached = false

    var body: some View {
        WorktreeSections(groups: groups, isExpanded: $showDetached) { tree in
            HStack(spacing: 0) {
                row(tree, last: groups.regular.last?.id == tree.id || groups.detached.last?.id == tree.id)
                if tree.detached && repo.trees.first?.id != tree.id && tree.ready {
                    DeleteDetachedWorktree(tree: tree)
                        .labelStyle(.iconOnly).controlSize(.small)
                }
            }
        }
        .padding(.leading, 13)
    }

    private func row(_ tree: Checkout, last: Bool) -> some View {
        let active = tree.path == library.selection
        return Button {
            library.select(tree.path)
        } label: {
            HStack(spacing: 8) {
                ZStack {
                    Path { path in
                        path.move(to: CGPoint(x: 9, y: -3))
                        path.addLine(to: CGPoint(x: 9, y: last ? 23 : 49))
                    }.stroke(.white.opacity(0.22), lineWidth: 1)
                    Circle().fill(Color.branchyInk).frame(width: 12, height: 12)
                    if tree.locked || tree.unavailable != nil {
                        Image(systemName: tree.locked ? "lock.fill" : "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    } else {
                        Circle().fill(active ? Color.branchyMint : .white.opacity(0.65)).frame(width: 7, height: 7)
                        if active { Circle().stroke(Color.branchyMint, lineWidth: 1).frame(width: 13, height: 13) }
                    }
                }.frame(width: 18, height: 46).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tree.label).font(.system(size: 13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.branchyMint : .white)
                    Text((tree.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.72))
                }.lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if tree.changes > 0 {
                    Text("\(tree.changes)").font(.caption.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 2).background(.white.opacity(0.10), in: Capsule())
                        .accessibilityLabel("\(tree.changes) changed")
                }
            }.padding(.horizontal, 8).contentShape(Rectangle())
        }
        .modifier(HoverRow(selected: active))
        .help(tree.path).contextMenu { WorktreeActions(repo: repo, tree: tree) }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct ProjectMatch: Identifiable {
    let repo: Repository
    let worktrees: WorktreeGroups
    let refs: [BranchRef]
    var id: String { repo.id }

    init?(_ repo: Repository, search: String, branches: Bool = false, remote: Bool = false) {
        self.repo = repo
        let all = search.isEmpty || repo.name.localizedCaseInsensitiveContains(search)
        let matches =
            all
            ? repo.trees
            : repo.trees.filter {
                $0.label.localizedCaseInsensitiveContains(search) || $0.path.localizedCaseInsensitiveContains(search)
            }
        worktrees = WorktreeGroups(matches, searching: !all)
        if branches || remote {
            let busy = Set(repo.trees.map(\.branch))
            refs = repo.refs.filter {
                ($0.remote ? remote : branches && !busy.contains($0.name))
                    && (all || $0.name.localizedCaseInsensitiveContains(search))
            }
        } else {
            refs = []
        }
        if matches.isEmpty && refs.isEmpty { return nil }
    }
}
