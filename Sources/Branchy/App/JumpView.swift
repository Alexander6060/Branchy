import SwiftUI

struct JumpView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.closeBranchyDialog) private var dismiss
    @State private var query = ""
    @State private var selected: String?
    @State private var showDetached = false

    private var matches: [Checkout] {
        let search = BranchQuery(query)
        return library.ordered.flatMap { repo in
            if search.isEmpty { return repo.trees }
            let name = repo.name
            return repo.trees.filter { search.score("\(name) \($0.path) \($0.label)") != nil }
        }
    }

    var body: some View {
        let groups = WorktreeGroups(matches, searching: !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        let rows = groups.visible(showDetached: showDetached)
        let target = rows.first { $0.path == selected } ?? rows.first
        VStack(alignment: .leading, spacing: 0) {
            Text("Jump to worktree").font(.system(size: 18, weight: .bold)).padding(.top, 18).padding(.horizontal, 18)
            BranchySearch("Find a repository or worktree", text: $query, autoFocus: true)
                .navigateResults { delta in
                    guard let target, let index = rows.firstIndex(of: target) else { return }
                    selected = rows[max(0, min(rows.count - 1, index + delta))].id
                }
                .onSubmit { if let target { open(target) } }.padding(16)
            Divider()
            if rows.isEmpty && groups.detached.isEmpty {
                BranchyEmpty("No matching worktrees", systemImage: "folder")
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            WorktreeSections(groups: groups, isExpanded: $showDetached) { tree in
                                Button {
                                    open(tree)
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: "arrow.triangle.branch").foregroundStyle(Color.branchyAccent)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(tree.label).fontWeight(.medium)
                                            Text((tree.path as NSString).abbreviatingWithTildeInPath)
                                                .font(.callout).foregroundStyle(Color.branchyDetail)
                                        }.lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 0)
                                        if tree.id == target?.id {
                                            Image(systemName: "return").foregroundStyle(Color.branchyDetail)
                                        }
                                    }.padding(9).contentShape(Rectangle())
                                }.buttonStyle(.plain).modifier(HoverRow(selected: tree.id == target?.id))
                                    .accessibilityAddTraits(tree.id == target?.id ? .isSelected : [])
                            }
                        }.padding(8)
                    }
                    .onChange(of: target?.id) { if let target { scroll.scrollTo(target.id) } }
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Open") { if let target { open(target) } }.buttonStyle(BranchyButton(.primary))
                    .keyboardShortcut(.defaultAction).disabled(target == nil)
            }.padding(12).background(Color.branchyPanel)
        }.frame(width: 560, height: 390)
            .onChange(of: query) { selected = nil }

    }

    private func open(_ tree: Checkout) {
        library.select(tree.path)
        dismiss()
    }
}
