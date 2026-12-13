import SwiftUI

struct HistoryTable<MenuContent: View>: View {
    let graph: HistoryGraph
    let path: String
    let branch: String
    @Binding var selected: String?
    let canLoadMore: Bool
    var loadMore: () async -> Void
    var showDiff: (HistoryEntry) -> Void
    @ViewBuilder var actions: (HistoryEntry) -> MenuContent

    var body: some View {
        GeometryReader { geometry in
            let graphWidth = max(
                66, min(geometry.size.width * 0.23, CGFloat(graph.layout.width) * 27 + 22),
                CGFloat(graph.layout.width - 1) * 16 + 38)
            let tableWidth = max(geometry.size.width, graphWidth + 295)
            ScrollView(.horizontal) {
                table(HistoryColumns(available: tableWidth, lanes: graph.layout.width, graph: graphWidth))
                    .frame(width: tableWidth, height: geometry.size.height)
            }
        }
        .background(Color.branchyCanvas)
    }

    private func table(_ widths: HistoryColumns) -> some View {
        VStack(spacing: 0) {
            widths.header
            Divider()
            HistoryRows(history: self, widths: widths)
        }
    }
}

// Every commit is 36 points tall. Let AppKit recycle visible rows without asking
// SwiftUI for layout constraints on every scroll step.
private struct HistoryRows<MenuContent: View>: NSViewRepresentable {
    let history: HistoryTable<MenuContent>
    let widths: HistoryColumns

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let table = CommitTable()
        table.headerView = nil
        table.backgroundColor = .clear
        table.style = .plain
        table.rowHeight = 36
        table.intercellSpacing = .zero
        table.selectionHighlightStyle = .none
        table.allowsEmptySelection = false
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = [.width]
        let column = NSTableColumn(identifier: .init("history"))
        column.resizingMask = .autoresizingMask
        column.width = widths.available
        table.addTableColumn(column)
        table.delegate = context.coordinator
        table.dataSource = context.coordinator
        table.target = context.coordinator
        table.doubleAction = #selector(Coordinator.openDiff)
        scroll.documentView = table
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let table = scroll.documentView as? NSTableView else { return }
        table.isEnabled = context.environment.isEnabled
        if table.tableColumns[0].width != widths.available { table.tableColumns[0].width = widths.available }
        context.coordinator.update(self, in: table)
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.paging?.cancel()
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        private var source: HistoryRows
        private var selected: String?
        private var updating = false
        var paging: Task<Void, Never>?
        private var graph: HistoryGraph { source.history.graph }
        private var more: Bool { graph.more && source.history.canLoadMore }

        init(_ source: HistoryRows) { self.source = source }

        func update(_ next: HistoryRows, in table: NSTableView) {
            let moved = source.history.path != next.history.path
            let reload =
                graph.id != next.history.graph.id || source.widths != next.widths
                || source.history.branch != next.history.branch
            let count = graph.rows.count
            let hadMore = more
            updating = true
            defer { updating = false }
            if graph.id != next.history.graph.id || !next.history.canLoadMore {
                paging?.cancel()
                paging = nil
            }
            source = next
            if reload {
                table.reloadData()
            } else if count != graph.rows.count || hadMore != more {
                table.noteNumberOfRowsChanged()
                if hadMore && count < graph.rows.count {
                    table.reloadData(forRowIndexes: [count], columnIndexes: [0])
                }
            }
            let previous = selected
            selected = source.history.selected
            if selected != previous || reload {
                if let index = graph.index(of: selected) {
                    table.selectRowIndexes([index], byExtendingSelection: false)
                    if moved || previous != selected { table.scrollRowToVisible(index) }
                } else {
                    table.deselectAll(nil)
                }
                if !reload && previous != nil {
                    let changed = [previous, selected].compactMap { graph.index(of: $0) }
                    table.reloadData(forRowIndexes: IndexSet(changed), columnIndexes: [0])
                }
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { graph.rows.count + (more ? 1 : 0) }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            graph.rows.indices.contains(row)
        }

        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table = notification.object as? NSTableView, table.isEnabled,
                graph.rows.indices.contains(table.selectedRow)
            else { return }
            source.history.selected = graph.rows[table.selectedRow].id
        }

        @objc func openDiff(_ table: NSTableView) {
            guard table.isEnabled, let entry = graph.entry(source.history.selected) else { return }
            source.history.showDiff(entry)
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row index: Int) -> NSView? {
            guard graph.rows.indices.contains(index) else {
                if more && paging == nil {
                    let load = source.history.loadMore
                    paging = Task { [weak self] in
                        guard !Task.isCancelled else { return }
                        await load()
                        if !Task.isCancelled { self?.paging = nil }
                    }
                }
                return NSHostingView(rootView: ProgressView().controlSize(.small).branchyChrome())
            }
            let row = graph.rows[index]
            let history = source.history
            let selection = history.$selected
            let actions = history.actions
            let content = HistoryTableRow(
                row: row, branch: history.branch, head: row.id == graph.tips.head,
                selected: row.id == history.selected, columns: source.widths
            )
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
            .accessibilityAction { selection.wrappedValue = row.id }
            .contextMenu { actions(row) }
            return host(content, in: tableView)
        }

        private func host<Content: View>(_ content: Content, in table: NSTableView) -> NSView {
            let id = NSUserInterfaceItemIdentifier("commit")
            if let cell = table.makeView(withIdentifier: id, owner: nil) as? NSHostingView<Content> {
                cell.rootView = content
                return cell
            }
            let cell = NSHostingView(rootView: content)
            cell.sizingOptions = []
            cell.identifier = id
            return cell
        }
    }
}

private final class CommitTable: NSTableView {
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 {
            sendAction(doubleAction, to: target)
        } else {
            super.keyDown(with: event)
        }
    }
}

private struct HistoryColumns: Equatable {
    let available: CGFloat
    let lanes: Int
    let graph: CGFloat
    var author: CGFloat { available - graph >= 435 ? min(130, available * 0.14) : 0 }
    var hash: CGFloat { available - graph >= 575 ? 76 : 0 }
    var date: CGFloat { 76 }
    var decoration: CGFloat { min(156, max(72, (available - graph - author - hash - date) * 0.5)) }

    var header: some View {
        HStack(spacing: 0) {
            Text("Graph").padding(.leading, 16).frame(width: graph, alignment: .leading)
            Text("Commit").frame(maxWidth: .infinity, alignment: .leading)
            if author > 0 { Text("Author").frame(width: author, alignment: .leading) }
            if hash > 0 { Text("SHA").frame(width: hash, alignment: .leading) }
            Text("Date").frame(width: date, alignment: .trailing)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(Color.branchyDetail)
        .padding(.horizontal, 8)
        .padding(.trailing, 16)
        .frame(height: 28)
        .background(Color.branchyPanel)
    }
}

private struct HistoryTableRow: View {
    let row: HistoryEntry
    let branch: String
    let head: Bool
    let selected: Bool
    let columns: HistoryColumns
    @State private var hovered = false

    private var primaryRef: HistoryRef? {
        row.refs.first { $0.kind == .local && $0.name == branch } ?? row.refs.first
    }

    var body: some View {
        HStack(spacing: 0) {
            HistoryLanes(row: row.graph, count: columns.lanes, tip: head || primaryRef != nil || !row.worktrees.isEmpty)
                .frame(width: columns.graph)
            HStack(spacing: 7) {
                decoration
                Text(verbatim: row.commit.subject).fontWeight(selected ? .medium : .regular)
                    .help(row.commit.subject)
                Spacer(minLength: 0)
            }
            .padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if columns.author > 0 {
                    Text(verbatim: row.commit.author).help(row.commit.email)
                        .padding(.trailing, 8).frame(width: columns.author, alignment: .leading)
                }
                if columns.hash > 0 {
                    Text(row.commit.shortID).monospaced().frame(width: columns.hash, alignment: .leading)
                }
                Text(relativeDate).monospacedDigit().frame(width: columns.date, alignment: .trailing)
                    .help(row.commit.date.formatted())
            }
            .font(.system(size: 12)).foregroundStyle(selected ? Color.primary : .branchyDetail)
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .padding(.trailing, 16)
        .frame(height: 36)
        .background(selected ? Color.branchyAccent.opacity(0.14) : .primary.opacity(hovered ? 0.05 : 0))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.branchyLine.opacity(0.55)).frame(height: 0.5) }
        .onHover { hovered = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    @ViewBuilder private var decoration: some View {
        let worktrees = row.worktrees.filter { !$0.detached }
        if head || primaryRef != nil || !worktrees.isEmpty {
            let color: Color = head ? .branchyAccent : HistoryLanes.color(row.graph.lane)
            let icon = primaryRef?.kind.icon ?? (head ? "scope" : "folder")
            let title =
                primaryRef?.name ?? (head ? "HEAD" : URL(fileURLWithPath: worktrees[0].path).lastPathComponent)
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                Text(verbatim: title).truncationMode(.middle)
                if row.refs.count > 1 { Text("+\(row.refs.count - 1)") }
                if !head && !worktrees.isEmpty && primaryRef != nil {
                    Image(systemName: "folder").font(.system(size: 10))
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 6).frame(height: 20)
            .foregroundStyle(head ? Color.branchyCanvas : color)
            .background(head ? color : color.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
            .frame(maxWidth: columns.decoration, alignment: .leading)
            .fixedSize(horizontal: true, vertical: true)
            .layoutPriority(1)
            .help((row.refs.map(\.name) + worktrees.map(\.path)).joined(separator: "\n"))
        }
    }

    private var relativeDate: String {
        let seconds = -row.commit.date.timeIntervalSinceNow
        if seconds >= 0 && seconds < 60 { return "Now" }
        if seconds >= 60 && seconds < 3600 { return "\(Int(seconds / 60))m ago" }
        if seconds >= 3600 && seconds < 86400 { return "\(Int(seconds / 3600))h ago" }
        let sameYear = Calendar.current.isDate(row.commit.date, equalTo: Date(), toGranularity: .year)
        return sameYear
            ? row.commit.date.formatted(.dateTime.month(.abbreviated).day())
            : row.commit.date.formatted(.dateTime.month(.abbreviated).year())
    }
}

private struct HistoryLanes: View {
    let row: HistoryLayout.Row
    let count: Int
    let tip: Bool

    static func color(_ lane: Int) -> Color {
        palette[lane % palette.count]
    }

    private static let palette: [Color] = [
        .branchyAccent, .branchyIndigo,
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 1, green: 0.63, blue: 0.38, alpha: 1)
                    : NSColor(srgbRed: 0.72, green: 0.28, blue: 0.05, alpha: 1)
            }), .blue, .pink, .purple, .teal, .brown,
    ]

    var body: some View {
        Canvas { context, size in
            let middle = size.height / 2
            let gap = min(27, (size.width - 38) / CGFloat(max(1, count - 1)))
            let weight = min(3, max(1, gap * 0.3))
            let paper = Color.branchyCanvas
            func x(_ index: Int) -> CGFloat { 22 + CGFloat(index) * gap }
            let center = CGPoint(x: x(row.lane), y: middle)
            func edge(_ index: Int, from start: CGFloat, to end: CGFloat) {
                var line = Path()
                line.move(to: CGPoint(x: x(index), y: start))
                line.addLine(to: CGPoint(x: x(index), y: end))
                context.stroke(line, with: .color(Self.color(index)), lineWidth: weight)
            }
            for lane in row.through { edge(lane, from: 0, to: size.height) }
            if row.incoming { edge(row.lane, from: 0, to: middle) }
            if row.omitted {
                var stem = Path()
                stem.move(to: CGPoint(x: center.x, y: 2))
                stem.addLine(to: CGPoint(x: center.x, y: size.height - 2))
                context.stroke(stem, with: .color(.secondary), style: StrokeStyle(lineWidth: 1.5, dash: [2, 3]))
            }
            for (index, lane) in row.outgoing.enumerated() {
                if lane == row.lane {
                    edge(lane, from: middle, to: size.height)
                    continue
                }
                var line = Path()
                line.move(to: center)
                line.addCurve(
                    to: CGPoint(x: x(lane), y: size.height),
                    control1: CGPoint(x: center.x, y: middle + 11),
                    control2: CGPoint(x: x(lane), y: middle + 7))
                let color = Self.color(index == 0 ? row.lane : lane)
                context.stroke(line, with: .color(paper), lineWidth: weight + 2)
                context.stroke(line, with: .color(color), lineWidth: weight)
            }
            func dot(_ radius: CGFloat, _ color: Color) {
                let rect = CGRect(x: center.x - radius, y: middle - radius, width: radius * 2, height: radius * 2)
                context.fill(Path(ellipseIn: rect), with: .color(color))
            }
            let color = Self.color(row.lane)
            if tip {
                dot(10, paper)
                dot(9, color)
                dot(6.4, paper)
                dot(4.1, color)
            } else if row.outgoing.count > 1 {
                dot(7, paper)
                dot(5.6, color)
                dot(2.4, paper)
            } else {
                dot(5.4, paper)
                dot(3.7, color)
            }
        }
        .accessibilityHidden(true)
    }
}
