import SwiftUI

// Group only the presentation. Git operations and repository identity always use the full snapshot.
struct WorktreeGroups {
    let regular: [Checkout]
    let detached: [Checkout]

    init(_ trees: [Checkout], searching: Bool = false) {
        // A deliberate search should find a detached folder without an extra step.
        regular = searching ? trees : trees.filter { !$0.detached }
        detached = searching ? [] : trees.filter(\.detached)
    }

    func visible(showDetached: Bool) -> [Checkout] {
        showDetached ? regular + detached : regular
    }
}

struct WorktreeSections<Row: View, Actions: View>: View {
    let groups: WorktreeGroups
    @Binding var isExpanded: Bool
    let row: (Checkout) -> Row
    let actions: () -> Actions

    init(
        groups: WorktreeGroups, isExpanded: Binding<Bool>,
        @ViewBuilder row: @escaping (Checkout) -> Row,
        @ViewBuilder actions: @escaping () -> Actions = { EmptyView() }
    ) {
        self.groups = groups
        _isExpanded = isExpanded
        self.row = row
        self.actions = actions
    }

    var body: some View {
        ForEach(groups.regular, content: row)
        if !groups.detached.isEmpty {
            HStack {
                disclosure
                if isExpanded { actions() }
            }
            if isExpanded { ForEach(groups.detached, content: row) }
        }
    }

    private var disclosure: some View {
        let count = groups.detached.count
        return Button {
            isExpanded.toggle()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .bold)).frame(width: 18)
                Text("Detached worktrees (\(count))").lineLimit(1)
            }
            .font(.callout.weight(.medium)).foregroundStyle(Color.branchyDetail)
            .padding(.horizontal, 8).frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).modifier(HoverRow())
        .accessibilityLabel("\(isExpanded ? "Hide" : "Show") detached worktrees (\(count))")
    }
}
