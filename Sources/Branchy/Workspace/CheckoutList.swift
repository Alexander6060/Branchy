import SwiftUI

// Part of the detail pane. The underlying graph or editor stays mounted so its
// selection, scroll position and uncommitted draft survive a canceled search.
struct CheckoutList: View {
    let repo: Repository
    let tree: Checkout
    let branches: BranchSearch?
    @Binding var open: Bool
    @EnvironmentObject private var library: Library
    @State private var query = ""
    @State private var highlighted: String?
    @State private var renaming: String?
    @State private var localName = ""
    @FocusState private var editingName: Bool

    var body: some View {
        let matches = branches?.matches(query: query) ?? []
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                BranchySearch("Find a branch to check out", text: $query, autoFocus: true)
                    .navigateResults { delta in
                        guard !matches.isEmpty else { return }
                        let index = matches.firstIndex { $0.id == highlighted } ?? (delta > 0 ? -1 : matches.count)
                        highlighted = matches[max(0, min(matches.count - 1, index + delta))].id
                    }
                    .onSubmit {
                        let selected = matches.first(where: { $0.id == highlighted })
                        if let ref = selected ?? (query.allSatisfy(\.isWhitespace) ? nil : matches.first) {
                            choose(ref)
                        }
                    }
                Button("Cancel") { open = false }.buttonStyle(BranchyButton())
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .background(Color.branchyPanel)
            Divider()
            if branches == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if matches.isEmpty {
                BranchyEmpty(
                    query.isEmpty ? "No branches yet" : "No matching branches",
                    systemImage: "arrow.triangle.branch",
                    description: query.isEmpty
                        ? "Make the first commit or fetch remote branches." : "Try fewer letters.")
            } else {
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 1, pinnedViews: .sectionHeaders) {
                            group("Local branches", matches.filter { !$0.remote })
                            group("Remote branches", matches.filter(\.remote))
                        }.padding(.horizontal, 14).padding(.bottom, 14)
                    }
                    .onChange(of: query) {
                        if let first = matches.first { scroll.scrollTo(first.id, anchor: .center) }
                    }
                    .onChange(of: highlighted) {
                        if let highlighted { scroll.scrollTo(highlighted, anchor: .center) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.branchyCanvas)
        .onChange(of: query) {
            highlighted = query.allSatisfy(\.isWhitespace) ? nil : matches.first?.id
            renaming = nil
            localName = ""
        }
        .onExitCommand { open = false }
    }

    @ViewBuilder private func group(_ title: String, _ refs: [BranchRef]) -> some View {
        if !refs.isEmpty {
            Section {
                ForEach(refs) { ref in
                    row(ref).id(ref.id)
                }
            } header: {
                HStack {
                    Label(title, systemImage: refs.first?.remote == true ? "network" : "arrow.triangle.branch")
                    Text("\(refs.count)").monospacedDigit()
                    Spacer()
                }
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.branchyDetail)
                .padding(.horizontal, 10).frame(height: 36).background(Color.branchyCanvas)
                .accessibilityAddTraits(.isHeader)
            }
        }
    }

    private func row(_ ref: BranchRef) -> some View {
        let target = repo.checkoutTarget(for: ref)
        let label: String
        let enabled: Bool
        switch target {
        case .local(let local, let owner):
            enabled = owner == nil
            if let owner {
                label =
                    owner.path == tree.path
                    ? "Current" : "In use · " + URL(fileURLWithPath: owner.path).lastPathComponent
            } else {
                label = ref.remote ? "Check out " + local.name : "Check out"
            }
        case .track(_, let name, let needsName):
            enabled = true
            label = needsName ? "Choose local name" : "Track as " + name
        case .unavailable:
            enabled = false
            label = "Remote unavailable"
        }
        return VStack(spacing: 4) {
            Button {
                choose(ref)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: label == "Current" ? "checkmark.circle.fill" : "arrow.triangle.branch")
                        .foregroundStyle(ref.remote ? Color.branchyIndigo : .branchyAccent)
                    Text(ref.name).fontWeight(.medium).layoutPriority(1)
                    Spacer(minLength: 8)
                    Text(ref.oid.prefix(8)).font(.system(.caption, design: .monospaced))
                        .foregroundStyle(Color.branchyDetail)
                    Text(label).font(.callout.weight(.medium))
                        .foregroundStyle(enabled ? Color.branchyAccent : .branchyDetail)
                        .frame(minWidth: 102, alignment: .trailing)
                }.lineLimit(1).truncationMode(.middle).padding(.horizontal, 11)
                    .frame(height: 38).contentShape(Rectangle())
            }
            .buttonStyle(.plain).modifier(HoverRow(selected: highlighted == ref.id))
            .accessibilityAddTraits(highlighted == ref.id ? .isSelected : [])
            .disabled(!enabled || library.working || library.loading)
            .accessibilityLabel("\(ref.name), \(label)").help("\(ref.name) · \(label)")
            if renaming == ref.id {
                HStack {
                    TextField("Local tracking branch", text: $localName)
                        .focused($editingName).onSubmit { choose(ref) }
                    Button("Check Out") { choose(ref) }.buttonStyle(BranchyButton(.primary))
                        .disabled(localName.isEmpty || repo.localBranch(localName) != nil)
                }.padding(.horizontal, 10).padding(.bottom, 8)
            }
        }
    }

    private func choose(_ ref: BranchRef) {
        guard !library.loading, !library.working, tree.ready else { return }
        let target = repo.checkoutTarget(for: ref)
        if case .track(_, _, true) = target, renaming != ref.id {
            localName = ""
            renaming = ref.id
            editingName = true
            return
        }
        if renaming == ref.id, localName.isEmpty || repo.localBranch(localName) != nil { return }
        guard let action = target.action(in: tree, named: renaming == ref.id ? localName : "") else { return }
        open = false
        library.perform(action)
    }
}
