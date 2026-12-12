import SwiftUI

struct QuickMenu: View {
    enum Location { case menuBar, workspace }

    @EnvironmentObject private var library: Library
    let location: Location
    let reveal: () -> Void
    @AppStorage("pinnedOnly") private var pinnedOnly = false
    @AppStorage("showBranches") private var showBranches = true
    @AppStorage("showRemote") private var showRemote = true
    @State private var search = ""
    @State private var expanded = Set<String>()
    @State private var expandedDetached = [String: Bool]()

    private var projects: [ProjectMatch] {
        library.ordered.compactMap { repo in
            guard !pinnedOnly || library.pinned.contains(repo.id) else { return nil }
            return ProjectMatch(repo, search: search, branches: showBranches, remote: showRemote)
        }
    }

    var body: some View {
        let visible = projects
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                BrandMark(size: 21)
                Text(location == .menuBar ? "Branchy" : "Quick Actions")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                if library.working || library.loading { ProgressView().controlSize(.small) }
                Button {
                    library.refresh(all: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel("Refresh all").help("Refresh all")
                SettingsLink { Image(systemName: "gearshape") }.accessibilityLabel("Settings").help("Settings")
            }.buttonStyle(BranchyButton(.plain)).padding(.horizontal, 14).padding(.vertical, 8)
            BranchySearch("Find a repository, worktree or branch", text: $search, autoFocus: true)
                .padding(.horizontal, 14).padding(.bottom, 12)
                .onSubmit {
                    guard let match = visible.first else { return }
                    if let tree = match.worktrees.visible(showDetached: expandedDetached[match.id] == true).first {
                        library.select(tree.path)
                    } else if !match.worktrees.detached.isEmpty {
                        expandedDetached[match.id] = true
                        return
                    } else if let branch = match.refs.first,
                        let target = match.repo.actionTarget(preferring: library.selection)
                    {
                        library.select(target.path, ref: branch.id)
                    } else {
                        return
                    }
                    reveal()
                }
            Divider()
            if visible.isEmpty {
                empty
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(visible) { group($0) }
                    }.padding(9)
                }.frame(height: menuHeight(visible))
            }
            Divider()
            HStack(spacing: 6) {
                if location == .menuBar {
                    Button("Open Branchy", action: reveal).buttonStyle(BranchyButton())
                }
                if !library.message.isEmpty {
                    Text(library.message).font(.caption).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(Color.branchyDetail).help(library.message)
                }
                Spacer()
                if location == .menuBar {
                    Button("Quit") { NSApp.terminate(nil) }.buttonStyle(BranchyButton(.plain))
                } else {
                    Button("Close", action: reveal).buttonStyle(BranchyButton()).help("Close (Esc)")
                }
            }.controlSize(.small).padding(.horizontal, 12).padding(.vertical, 9).background(Color.branchyPanel)
        }
        .frame(width: 405).background(Color.branchyCanvas)
        .onAppear {
            search = ""
            expandedDetached.removeAll()
            library.start()
            library.refresh(force: false, all: true)
        }
        .onChange(of: library.sheet?.id) { if library.sheet != nil { reveal() } }
        .onChange(of: library.failure) { if library.failure != nil { reveal() } }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            if !search.isEmpty {
                Text("No matches").font(.headline)
                Button("Clear search") { search = "" }
            } else if library.loading {
                ProgressView("Opening repositories…")
            } else if pinnedOnly && !library.repositories.isEmpty {
                Text("No pinned repositories").font(.headline)
                Button("Show all repositories") { pinnedOnly = false }
            } else {
                Text("No repositories yet").font(.headline)
                Button("Scan This Mac") { library.sheet = .discover }
            }
        }.buttonStyle(BranchyButton()).frame(maxWidth: .infinity, minHeight: 120)
    }

    private func menuHeight(_ matches: [ProjectMatch]) -> CGFloat {
        let rows = matches.reduce(0) { height, match in
            let refs = match.refs.isEmpty ? 0 : isExpanded(match) ? min(match.refs.count, 13) + 1 : 1
            let trees = match.worktrees.visible(showDetached: expandedDetached[match.id] == true)
            let disclosure = match.worktrees.detached.isEmpty ? 0 : 33
            return height + 37 + trees.count * 48 + disclosure + refs * 30
        }
        return min(405, CGFloat(rows + 25))
    }

    private func isExpanded(_ match: ProjectMatch) -> Bool { !search.isEmpty || expanded.contains(match.id) }

    @ViewBuilder private func group(_ match: ProjectMatch) -> some View {
        let repo = match.repo
        let target = repo.actionTarget(preferring: library.selection)
        HStack(spacing: 4) {
            Label(repo.name, systemImage: "folder").font(.headline).lineLimit(1)
            Spacer()
            if let target, target.ready {
                Button {
                    library.perform(RepoAction(.fetch, target))
                } label: {
                    Image(systemName: "arrow.triangle.2.circlepath")
                }
                .disabled(repo.remotes.isEmpty || library.working).accessibilityLabel("Fetch \(repo.name)").help(
                    "Fetch all")
                Button {
                    library.present(.worktree, target)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New worktree").help("New worktree")
            }
        }.buttonStyle(BranchyButton(.plain)).controlSize(.small).padding(.horizontal, 6).frame(height: 30)
        WorktreeSections(
            groups: match.worktrees,
            isExpanded: Binding(get: { expandedDetached[repo.id] == true }, set: { expandedDetached[repo.id] = $0 })
        ) { tree in
            HStack(spacing: 3) {
                Button {
                    library.select(tree.path)
                    reveal()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: tree.ready ? "arrow.triangle.branch" : "archivebox")
                            .foregroundStyle(Color.branchyAccent).frame(width: 17)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(tree.label).fontWeight(.medium)
                            Text((tree.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(
                                Color.branchyDetail)
                        }.lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                        if tree.changes > 0 { Text("\(tree.changes)").font(.caption.monospacedDigit()) }
                    }.frame(height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).help(tree.path)
                if tree.ready && !tree.detached && !repo.remotes.isEmpty {
                    Button {
                        library.pull(repo, into: tree)
                    } label: {
                        Image(systemName: "arrow.down")
                    }
                    .accessibilityLabel("Pull \(tree.label)").help("Pull \(tree.label)")
                    .disabled(!repo.tracks(tree) || library.working)
                    Button {
                        library.push(repo, from: tree)
                    } label: {
                        Image(systemName: "arrow.up")
                    }
                    .accessibilityLabel("Push \(tree.label)").help(
                        repo.tracks(tree) ? "Push \(tree.label)" : "Publish \(tree.label)"
                    )
                    .disabled(library.working)
                }
                ActionMenu {
                    Button("New Branch…") { library.present(.branch, tree) }.disabled(!tree.ready)
                    Button("Changes") {
                        library.select(tree.path, page: .changes)
                        reveal()
                    }
                    FolderActions(path: tree.path)
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 23, height: 25)
                }.fixedSize().accessibilityLabel(
                    "Actions for \(tree.label)")
            }.buttonStyle(BranchyButton(.plain)).controlSize(.small)
                .padding(.horizontal, 7).modifier(HoverRow(selected: library.selection == tree.path))
        }
        if !match.refs.isEmpty, let target {
            let open = isExpanded(match)
            if search.isEmpty {
                Button {
                    if open { expanded.remove(repo.id) } else { expanded.insert(repo.id) }
                } label: {
                    Label("Other branches (\(match.refs.count))", systemImage: open ? "chevron.down" : "chevron.right")
                        .font(.callout.weight(.medium)).foregroundStyle(Color.branchyDetail)
                }.buttonStyle(BranchyButton(.plain)).controlSize(.small)
            } else {
                Text("Matching branches (\(match.refs.count))")
                    .font(.callout.weight(.medium)).foregroundStyle(Color.branchyDetail).padding(.horizontal, 7)
            }
            if open {
                ForEach(match.refs) { ref in
                    HStack {
                        Button {
                            library.select(target.path, ref: ref.id)
                            reveal()
                        } label: {
                            Label(ref.name, systemImage: ref.remote ? "network" : "arrow.triangle.branch")
                                .lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        ActionMenu {
                            RefActions(repo: repo, tree: target, ref: ref, reveal: reveal)
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 23, height: 25)
                        }.fixedSize().accessibilityLabel(
                            "Actions for \(ref.name)")
                    }.padding(.horizontal, 7).frame(height: 27).modifier(HoverRow())
                }
            }
        }
        Divider()
    }
}
