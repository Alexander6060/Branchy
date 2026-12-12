import SwiftUI

struct WorktreeRow: View {
    let repo: Repository
    let tree: Checkout
    @EnvironmentObject private var library: Library

    private var current: Bool { library.selection == tree.path }
    private var primary: Bool { repo.trees.first?.path == tree.path }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: primary ? "folder" : "arrow.triangle.branch")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(current ? Color.branchyAccent : .branchyDetail)
                .frame(width: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(tree.label).font(.system(size: 14, weight: .semibold))
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(tree.label)
                    if current {
                        Text("Current").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.branchyAccent).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.branchyAccent.opacity(0.1), in: RoundedRectangle(cornerRadius: 4))
                            .fixedSize()
                    }
                }
                Text((tree.path as NSString).abbreviatingWithTildeInPath)
                    .foregroundStyle(Color.branchyDetail).font(.system(size: 12)).lineLimit(1)
                    .truncationMode(.middle).textSelection(.enabled).help(tree.path)
                HStack(spacing: 7) {
                    Text(primary ? "Primary" : "Linked").fontWeight(.medium)
                    status
                }
                .font(.system(size: 12)).foregroundStyle(Color.branchyDetail)
            }
            Spacer(minLength: 0)
            if tree.unavailable == nil {
                HStack(spacing: 5) {
                    if !current {
                        Button("Open") { library.select(tree.path) }
                            .accessibilityLabel("Open Worktree \(tree.label)")
                            .help("Open \(tree.path) in Branchy")
                    }
                    if tree.ready && !primary { maintenance }
                }.controlSize(.small).fixedSize()
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 14).modifier(HoverRow())
        .contentShape(Rectangle()).contextMenu { WorktreeActions(repo: repo, tree: tree) }
    }

    @ViewBuilder private var status: some View {
        if let reason = tree.unavailable {
            Text(reason).lineLimit(2).foregroundStyle(Color.branchyDanger).help(reason)
        } else if !tree.bare {
            if tree.locked { Image(systemName: "lock.fill").accessibilityLabel("Locked") }
            if let operation = tree.operation {
                Text("\(operation.capitalized) in progress").foregroundStyle(Color.branchyIndigo).lineLimit(2)
            } else if tree.changes > 0 {
                Button {
                    library.select(tree.path, page: .changes)
                } label: {
                    Text("\(tree.changes) changed").foregroundStyle(Color.branchyIndigo).lineLimit(2)
                }.buttonStyle(.plain).help("Review changes in \(tree.label)")
            } else {
                Label("Clean", systemImage: "checkmark.circle").foregroundStyle(Color.branchyAccent)
            }
            if tree.ahead + tree.behind > 0 {
                Text("↑\(tree.ahead)  ↓\(tree.behind)").monospacedDigit()
                    .accessibilityLabel("\(tree.ahead) ahead, \(tree.behind) behind")
            }
        }
    }

    @ViewBuilder private var maintenance: some View {
        let busy = library.working || library.loading
        Button {
            library.perform(RepoAction(tree.locked ? .unlock : .lock, tree))
        } label: {
            Image(systemName: tree.locked ? "lock.open" : "lock")
        }
        .buttonStyle(BranchyButton(.plain)).disabled(busy)
        .accessibilityLabel("\(tree.locked ? "Unlock" : "Lock") Worktree \(tree.label)")
        .help(tree.locked ? "Unlock to allow moving or removal" : "Lock worktree")
        Button {
            library.present(.move, tree)
        } label: {
            Image(systemName: "folder.badge.gearshape")
        }
        .buttonStyle(BranchyButton(.plain)).disabled(busy || tree.locked)
        .accessibilityLabel("Move Worktree \(tree.label)").help("Move worktree")
        Button {
            library.present(.remove, tree)
        } label: {
            Label("Remove", systemImage: "trash")
        }
        .buttonStyle(BranchyButton(.destructive))
        .accessibilityLabel("Remove Worktree \(tree.label)")
        .disabled(busy || tree.worktreeRemovalBlock != nil)
        .help(tree.worktreeRemovalBlock ?? "Remove the worktree folder after review")
    }
}

extension Checkout {
    // Deletion still rechecks the Git state, including ignored files, at execution time.
    var worktreeRemovalBlock: String? {
        if let unavailable { return unavailable }
        if bare { return "Bare repositories have no working folder to remove." }
        if locked { return "Unlock this worktree before removal." }
        if operation != nil { return "Finish or abort the current operation before removal." }
        if changes > 0 { return "Commit or stash your changes before removal." }
        return nil
    }
}
