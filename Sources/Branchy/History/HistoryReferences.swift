import SwiftUI

// History navigation changes a graph or comparison target. It never checks out
// a branch, even when a branch and tag have the same display name.
struct HistoryReferences: View {
    let tips: HistoryTips
    let selection: String
    let includeAll: Bool
    let choose: (String) -> Void
    @State private var query = ""
    @State private var showDetached = false

    var body: some View {
        let groups = Self.matching(tips.refs, query: query)
        let detached = tips.trees.filter {
            $0.detached && !$0.head.isEmpty && (query.isEmpty || $0.head.localizedCaseInsensitiveContains(query))
        }
        VStack(spacing: 0) {
            BranchySearch("Find a branch or tag", text: $query, autoFocus: true)
                .padding(10)
                .onSubmit {
                    if !query.isEmpty, let id = groups.first?.refs.first?.id ?? detached.first?.head { choose(id) }
                }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if query.isEmpty {
                        if includeAll { option("All branches", icon: "scope", id: "") }
                        if tips.head != nil { option("Current HEAD", icon: "circle.inset.filled", id: "HEAD") }
                    }
                    ForEach(groups, id: \.kind) { group in
                        heading(group.kind.rawValue)
                        ForEach(group.refs) { ref in
                            option(ref.name, icon: ref.kind.icon, id: ref.id)
                        }
                    }
                    WorktreeSections(
                        groups: WorktreeGroups(detached, searching: !query.isEmpty),
                        isExpanded: $showDetached
                    ) { tree in
                        option(tree.label, icon: "folder", id: tree.head).help(tree.path)
                    }
                    if !query.isEmpty && groups.isEmpty && detached.isEmpty {
                        Text("No matching references").foregroundStyle(Color.branchyDetail).padding(8)
                    }
                }.padding(8)
            }
        }.frame(width: 320, height: 330).background(Color.branchyCanvas)
    }

    static func matching(_ refs: [HistoryRef], query: String) -> [(kind: HistoryRef.Kind, refs: [HistoryRef])] {
        let search = BranchQuery(query)
        let grouped = Dictionary(grouping: refs, by: \.kind)
        return HistoryRef.Kind.allCases.compactMap { kind in
            guard let options = grouped[kind] else { return nil }
            if search.isEmpty { return (kind, options) }
            let matches = options.compactMap { ref in
                search.score(ref.name).map { (ref, $0) }
            }.sorted { $0.1 > $1.1 }.map(\.0)
            return matches.isEmpty ? nil : (kind, matches)
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.callout.weight(.semibold)).foregroundStyle(Color.branchyDetail)
            .accessibilityAddTraits(.isHeader).padding(.leading, 8).padding(.top, 10).padding(.bottom, 3)
    }

    private func option(_ title: String, icon: String, id: String) -> some View {
        Button {
            choose(id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).foregroundStyle(Color.branchyAccent).frame(width: 16)
                Text(verbatim: title).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if selection == id { Image(systemName: "checkmark").foregroundStyle(Color.branchyAccent) }
            }.padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
        }.buttonStyle(.plain).modifier(HoverRow(selected: selection == id))
            .accessibilityAddTraits(selection == id ? .isSelected : []).help(title)
    }
}
