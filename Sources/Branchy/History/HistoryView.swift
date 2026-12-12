import SwiftUI

struct HistoryView: View {
    let path: String
    let branch: String
    let revision: Int
    let focus: String?
    let onRefresh: () -> Void

    @State private var graph = HistoryGraph()
    @State private var filter = HistoryFilter()
    @State private var selected: String?
    @State private var loading = true
    @State private var generation = 0
    @State private var error: String?
    @State private var sheet: HistorySheet?
    @State private var notice = ""
    @State private var failure: String?
    @State private var showScope = false
    @State private var showFilters = false
    @State private var showInspector = true
    @MainActor private static var positions: [String: Position] = [:]

    private struct Position {
        let selected: String?
        let filter: HistoryFilter
        let count: Int
    }

    private struct Request: Hashable {
        let path: String
        let revision: Int
        let filter: HistoryFilter
    }

    private var entry: HistoryEntry? { graph.entry(selected) }
    private var request: Request { Request(path: path, revision: revision, filter: filter) }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                toolbar
                Divider()
                if filter.omitsCommits || graph.tips.shallow || !notice.isEmpty { info }
                content
            }
            .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
            .layoutPriority(1)
            if showInspector, let entry {
                HistoryInspector(
                    path: path, row: entry, head: entry.id == graph.tips.head,
                    jump: jump, fileHistory: fileHistory,
                    diff: { file, blame in sheet = .diff(entry, file, blame, false) }
                ) {
                    menu(entry)
                }
                .id(entry.id)
                .frame(minWidth: 305, idealWidth: 325, maxWidth: 440)
            }
        }
        .onChange(of: focus, initial: true) { previous, target in
            if let target {
                filter = HistoryFilter(ref: target)
                selected = nil
            } else if previous != nil {
                filter = HistoryFilter()
            } else if let position = Self.positions[path] {
                selected = position.selected
                filter = position.filter
            }
        }
        .onDisappear { Self.positions[path] = Position(selected: selected, filter: filter, count: graph.rows.count) }
        .task(id: request) { await load() }
        .branchyDialog(item: $sheet) { presentation in
            switch presentation {
            case .operation(let action):
                HistoryOperationSheet(operation: action) { message, failed in
                    if failed { failure = message } else { notice = message }
                    onRefresh()
                }
            case .diff(let row, let file, let blame, let compare):
                HistoryDiff(
                    path: path, row: row, tips: graph.tips, compare: compare,
                    fileHistory: fileHistory, selected: file?.id, blame: blame)
            }
        }
        .branchyDialog(isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            BranchyNotice(title: "Couldn’t finish the operation", message: failure ?? "")
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Button {
                showScope.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "scope").accessibilityHidden(true)
                    Text(scopeName).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    Image(systemName: "chevron.down").font(.caption2.weight(.bold))
                }.foregroundStyle(filter.ref.isEmpty ? Color.branchyDetail : .branchyAccent)
            }
            .buttonStyle(BranchyButton(.plain))
            .popover(isPresented: $showScope) {
                HistoryReferences(tips: graph.tips, selection: filter.ref, includeAll: true) { ref in
                    filter.ref = ref
                    showScope = false
                }
            }
            .frame(minWidth: 85, idealWidth: 123, maxWidth: 175, alignment: .leading)
            .accessibilityLabel("History scope, \(scopeName)")
            Spacer(minLength: 0)
            BranchySearch("Message or SHA", text: $filter.message, findShortcut: true)
                .frame(minWidth: 75, maxWidth: 230)
            HStack(spacing: 0) {
                if let entry {
                    Button {
                        present(.branch, entry)
                    } label: {
                        Image(systemName: "arrow.triangle.branch").foregroundStyle(Color.branchyAccent)
                    }
                    .help("New branch at \(entry.commit.shortID)").accessibilityLabel("New branch at selected commit")
                }
                Button {
                    showFilters.toggle()
                } label: {
                    Image(
                        systemName: filter.omitsCommits
                            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease"
                    )
                    .foregroundStyle(filter.omitsCommits ? Color.branchyAccent : .branchyDetail)
                }
                .help("Filter history").accessibilityLabel("Filter history")
                .popover(isPresented: $showFilters) { filters }
                Button {
                    showInspector.toggle()
                } label: {
                    Image(systemName: "sidebar.right")
                }
                .help("Toggle commit details").accessibilityLabel("Toggle commit details")
            }
            .buttonStyle(BranchyButton(.plain))
        }
        .padding(.leading, 14).padding(.trailing, 8).frame(height: 48)
        .background(Color.branchyPanel)
    }

    private var scopeName: String {
        if filter.ref.isEmpty { return "All branches" }
        if let ref = graph.tips.refs.first(where: { $0.id == filter.ref }) { return ref.name }
        return filter.ref.count >= 40 ? String(filter.ref.prefix(7)) : filter.ref
    }

    private var filters: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Filter history").font(.system(size: 15, weight: .semibold))
            BranchySearch("Author name or email", text: $filter.author, autoFocus: true)
            BranchySearch("File or folder path", text: $filter.file)
            Toggle("Merge commits only", isOn: $filter.mergesOnly)
            HStack {
                Button("Clear filters") { filter = HistoryFilter(ref: filter.ref) }.buttonStyle(BranchyButton())
                    .disabled(!filter.omitsCommits)
                Spacer()
                Button("Done") { showFilters = false }.buttonStyle(BranchyButton(.primary)).keyboardShortcut(
                    .defaultAction)
            }
        }
        .padding(16).frame(width: 304).background(Color.branchyCanvas)
    }

    private var info: some View {
        HStack(spacing: 8) {
            if !notice.isEmpty {
                Text(verbatim: notice).foregroundStyle(Color.branchyAccent)
                Spacer()
                Button {
                    notice = ""
                } label: {
                    Image(systemName: "xmark")
                }.buttonStyle(BranchyButton(.plain)).controlSize(.small).accessibilityLabel("Dismiss notice")
            } else {
                if graph.tips.shallow { Text("Shallow history") }
                if filter.omitsCommits {
                    Text(
                        filter.file.isEmpty ? "Filtered history · ancestry hidden" : filter.file + " · ancestry hidden"
                    )
                    .lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Clear filters") { filter = HistoryFilter(ref: filter.ref) }.buttonStyle(
                        BranchyButton(.plain)
                    ).controlSize(.small)
                }
                Spacer(minLength: 0)
            }
        }
        .font(.callout).foregroundStyle(Color.branchyDetail)
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(Color.branchyAccent.opacity(0.06))
    }

    @ViewBuilder private var content: some View {
        if let error {
            VStack(spacing: 12) {
                BranchyEmpty("Can’t read history", systemImage: "exclamationmark.triangle", description: error)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if filter != HistoryFilter() { Button("Show all branches") { filter = HistoryFilter() } }
                    Button("Refresh", action: onRefresh)
                }.buttonStyle(BranchyButton())
            }.padding(.bottom, 20).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if graph.rows.isEmpty {
            if loading {
                ProgressView("Reading history…").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filter != HistoryFilter() {
                VStack(spacing: 12) {
                    BranchyEmpty("No matching commits", systemImage: "magnifyingglass")
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Clear filters") { filter = HistoryFilter() }.buttonStyle(BranchyButton())
                }.padding(.bottom, 20).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                BranchyEmpty(
                    "No commits yet", systemImage: "arrow.triangle.branch",
                    description: graph.tips.bare
                        ? "Push a branch or create a worktree to get started."
                        : "Open Changes to stage your files and make the first commit.")
            }
        } else {
            HistoryTable(
                graph: graph, branch: branch, selected: $selected,
                canLoadMore: !loading && graph.filter == filter, loadMore: more,
                showDiff: { sheet = .diff($0, nil, false, false) }, actions: menu)
        }
    }

    @ViewBuilder private func menu(_ row: HistoryEntry) -> some View {
        Button("View diff…") { sheet = .diff(row, nil, false, false) }
        Button("Compare from here…") { sheet = .diff(row, nil, false, true) }
        Button("Copy commit SHA") { historyCopy(row.id) }
        Divider()
        Button("New branch here…") { present(.branch, row) }
        Button("New tag here…") { present(.tag, row) }
        if !graph.tips.bare && graph.tips.head != nil {
            Divider()
            Button("Cherry-pick…") { present(.cherryPick, row) }.disabled(row.id == graph.tips.head)
            Button("Revert…") { present(.revert, row) }
            Button("Interactive rebase after this commit…") { present(.rebase, row) }.disabled(
                row.id == graph.tips.head)
            Button("Reset to this commit…") { present(.reset, row) }.disabled(row.id == graph.tips.head)
        }
    }

    private func present(_ kind: HistoryOperation.Kind, _ row: HistoryEntry) {
        selected = row.id
        sheet = .operation(
            HistoryOperation(path: path, branch: branch, head: graph.tips.head, commit: row.commit, kind: kind))
    }

    private func jump(_ id: String) {
        if graph.entry(id) != nil { selected = id } else { filter = HistoryFilter(ref: id) }
    }

    private func fileHistory(_ path: String) {
        filter = HistoryFilter(ref: filter.ref, file: path)
    }

    private func load() async {
        generation += 1
        loading = true
        do {
            let sameQuery = graph.filter == filter
            if !sameQuery && filter.omitsCommits { try await Task.sleep(for: .milliseconds(180)) }
            let previousCount = sameQuery ? graph.rows.count : 0
            let saved = Self.positions[path]
            let savedCount = graph.rows.isEmpty && saved?.filter == filter ? (saved?.count ?? 0) : 0
            let result = try await HistoryGraph.read(
                at: path, filter: filter,
                limit: max(HistoryGraph.pageSize, previousCount, savedCount))
            try Task.checkCancellation()
            let retained = sameQuery || graph.rows.isEmpty ? result.entry(selected) : nil
            let current = filter.ref.isEmpty ? result.entry(result.tips.head) : nil
            selected = retained?.id ?? current?.id ?? result.rows.first?.id
            graph = result
            error = nil
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            graph = HistoryGraph()
        }
        loading = false
    }

    private func more() async {
        guard !loading, graph.filter == filter else { return }
        let current = generation
        do {
            let result = try await graph.nextPage(at: path)
            guard !Task.isCancelled, generation == current else { return }
            graph = result
        } catch {
            if !Task.isCancelled && generation == current { self.error = error.localizedDescription }
        }
    }
}

private enum HistorySheet: Identifiable {
    case operation(HistoryOperation)
    case diff(HistoryEntry, HistoryFile?, Bool, Bool)

    var id: String {
        switch self {
        case .operation(let operation): operation.kind.rawValue
        case .diff(let row, _, _, _): row.id
        }
    }
}
