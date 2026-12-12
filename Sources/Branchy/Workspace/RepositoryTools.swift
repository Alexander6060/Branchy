import SwiftUI

struct RepositoryTools: View {
    let repo: Repository
    let tree: Checkout
    @EnvironmentObject private var library: Library
    @State private var section = RepositorySection.worktrees

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 4) {
                ForEach(RepositorySection.allCases) { item in
                    let active = section == item
                    Button {
                        section = item
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.icon).frame(width: 17)
                            Text(item.rawValue)
                            Spacer(minLength: 0)
                        }
                        .font(.system(size: 13, weight: active ? .semibold : .medium))
                        .foregroundStyle(active ? Color.branchyAccent : .branchyDetail)
                        .padding(.horizontal, 10).frame(height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).modifier(HoverRow(selected: active))
                    .accessibilityAddTraits(active ? .isSelected : [])
                }
                Spacer()
                Divider().padding(.bottom, 6)
                Button {
                    library.present(.identity, tree)
                } label: {
                    Label("Commit Identity", systemImage: "person.crop.circle")
                }
                .buttonStyle(BranchyButton(.plain)).disabled(library.working || library.loading)
                .help("Set author name and email for \(repo.name)")
            }
            .padding(.horizontal, 10).padding(.vertical, 16).frame(width: 166)
            .background(Color.branchyPanel)
            Divider()
            RepositoryPane(section: section, repo: repo, tree: tree)
                .id(section)
        }
        .background(Color.branchyCanvas)
    }
}

private struct RepositoryPane: View {
    let section: RepositorySection
    let repo: Repository
    let tree: Checkout
    @EnvironmentObject private var library: Library
    @State private var query = ""
    @State private var showDetached = false
    @State private var rows: [RepositoryRecord]?
    @State private var issue: String?
    @State private var preview: RepositoryRecord?

    private var busy: Bool { library.working || library.loading }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(section.rawValue).font(.system(size: 20, weight: .bold))
                    .tracking(-0.35).accessibilityAddTraits(.isHeader)
                Spacer()
                primaryAction.buttonStyle(BranchyButton(.primary)).disabled(busy)
            }
            .padding(.horizontal, 20).padding(.top, 18)
            HStack(spacing: 6) {
                BranchySearch("Filter \(section.rawValue.lowercased())", text: $query, findShortcut: true)
                    .frame(maxWidth: 340)
                Spacer(minLength: 0)
                if section == .worktrees {
                    Group {
                        Button("Repair…") { library.present(.repair, tree) }
                            .help("Repair Git links to worktree folders")
                        Button("Prune…") { library.present(.prune, tree) }
                            .help("Review missing worktrees before removing their records")
                    }.disabled(busy)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .buttonStyle(BranchyButton())
        .task(id: library.revision) {
            do {
                let fresh = try await section.records(at: tree.path)
                guard !Task.isCancelled else { return }
                rows = fresh
                issue = nil
            } catch {
                guard !Task.isCancelled else { return }
                issue = error.localizedDescription
            }
        }
        .branchyDialog(item: $preview) { record in
            StashPreview(record: record, path: tree.path)
        }
    }

    @ViewBuilder private var primaryAction: some View {
        switch section {
        case .worktrees: create(.worktree, title: "New Worktree")
        case .stashes: create(.stash, title: "Stash Changes", symbol: "archivebox").disabled(!tree.ready)
        case .tags: create(.tag, title: "Create Tag")
        case .remotes: create(.addRemote, title: "Add Remote")
        case .recovery:
            Text("Restore a commit on a new branch.").font(.callout).foregroundStyle(Color.branchyDetail)
        }
    }

    private func create(_ kind: RepoAction.Kind, title: String, symbol: String = "plus") -> some View {
        Button {
            library.present(kind, tree)
        } label: {
            Label(title, systemImage: symbol)
        }
    }

    @ViewBuilder private var content: some View {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if section == .worktrees {
            let matches = repo.trees.filter {
                filter.isEmpty || $0.label.localizedCaseInsensitiveContains(filter)
                    || $0.path.localizedCaseInsensitiveContains(filter)
                    || $0.head.localizedCaseInsensitiveContains(filter)
            }
            if matches.isEmpty {
                empty(filtered: !filter.isEmpty)
            } else {
                let groups = WorktreeGroups(matches, searching: !filter.isEmpty)
                RepositoryActionList {
                    WorktreeSections(groups: groups, isExpanded: $showDetached) { checkout in
                        WorktreeRow(repo: repo, tree: checkout)
                        Divider()
                    } actions: {
                        Spacer()
                        DeleteCleanDetachedWorktrees(repo: repo).padding(.trailing, 8)
                    }
                }
            }
        } else if let issue {
            VStack(spacing: 12) {
                Text("Couldn’t load \(section.rawValue.lowercased())").font(.headline)
                Text(issue).foregroundStyle(Color.branchyDetail).lineLimit(6).textSelection(.enabled)
                Button("Try Again") { library.refresh() }
            }.padding(24)
        } else if let rows {
            let matches = rows.filter { $0.matches(filter) }
            if matches.isEmpty {
                empty(filtered: !filter.isEmpty)
            } else {
                RepositoryActionList {
                    ForEach(matches) { row in
                        record(row)
                        Divider()
                    }
                }
            }
        } else {
            ProgressView("Loading \(section.rawValue.lowercased())…")
        }
    }

    @ViewBuilder private func empty(filtered: Bool) -> some View {
        if !filtered {
            let title = section == .recovery ? "No recovery points yet" : "No \(section.rawValue.lowercased()) yet"
            BranchyEmpty(title, systemImage: section.icon, description: section.emptyHint)
        } else {
            VStack(spacing: 8) {
                BranchyEmpty("No matches", systemImage: "magnifyingglass")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Clear Filter") { query = "" }
            }
        }
    }

    private func record(_ row: RepositoryRecord) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(row.key).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled).help(row.key)
                    if let sha = row.object {
                        Button {
                            library.select(tree.path, ref: sha)
                        } label: {
                            Text(sha.prefix(8)).font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(Color.branchyIndigo)
                        }
                        .buttonStyle(BranchyButton(.plain)).fixedSize()
                        .accessibilityLabel("View \(sha.prefix(8)) in History").help("View in History")
                    }
                }
                Text(row.detail).foregroundStyle(Color.branchyDetail).lineLimit(2)
                    .truncationMode(.middle).textSelection(.enabled).help(row.detail)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) { controls(row) }.fixedSize().disabled(busy)
        }
        .controlSize(.small).padding(.horizontal, 8).padding(.vertical, 10).modifier(HoverRow())
    }

    @ViewBuilder private func controls(_ row: RepositoryRecord) -> some View {
        switch section {
        case .stashes:
            Button("View Diff") { preview = row }
            Button("Apply") { library.present(.apply, tree, source: row.key, object: row.object) }
                .disabled(!tree.ready).help("Restore changes and keep the stash")
            Button("Pop") { library.present(.pop, tree, source: row.key, object: row.object) }
                .disabled(!tree.ready).help("Restore changes and drop the stash on success")
            Button("Drop") { library.present(.drop, tree, source: row.key, object: row.object) }
                .buttonStyle(BranchyButton(.destructive))
        case .tags:
            Button("Push") { library.present(.pushTag, tree, source: row.key, object: row.object) }
                .disabled(repo.remotes.isEmpty)
            Button("Delete") { library.present(.untag, tree, source: row.key, object: row.object) }
                .buttonStyle(BranchyButton(.destructive))
        case .remotes:
            Button("Change URL") { library.present(.remoteURL, tree, source: row.key) }
            Button("Remove") { library.present(.deleteRemote, tree, source: row.key) }
                .buttonStyle(BranchyButton(.destructive))
        case .recovery:
            Button("Recover as Branch") { library.present(.restore, tree, source: row.object ?? row.key) }
        case .worktrees: EmptyView()
        }
    }
}

private struct StashPreview: View {
    let record: RepositoryRecord
    let path: String
    @Environment(\.closeBranchyDialog) private var close
    @State private var patch: String?
    @State private var issue: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(record.key).font(.headline)
                Text(record.detail).lineLimit(1).foregroundStyle(Color.branchyDetail)
                Spacer()
                Button("Done", action: close).buttonStyle(BranchyButton()).keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            Group {
                if let issue {
                    Text(issue).padding().textSelection(.enabled)
                } else if let patch {
                    PatchView(text: patch)
                } else {
                    ProgressView("Loading changes…")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 420, idealWidth: 850, maxWidth: 850, minHeight: 300, idealHeight: 550, maxHeight: 550)
        .background(Color.branchyCanvas)
        .task(id: record.object) {
            do { patch = try await record.stashDiff(at: path) } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}
