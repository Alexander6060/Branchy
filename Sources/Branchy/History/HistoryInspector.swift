import SwiftUI

struct HistoryMessagePreview {
    let subject: String
    let body: String
    let shortened: Bool

    init(subject: String, body: String) {
        let title = subject.prefix(80)
        var lines = 1
        let excerpt = body.prefix(120).prefix { character in
            if character.isNewline { lines += 1 }
            return lines <= 3
        }
        let longSubject = title.endIndex != subject.endIndex
        let longBody = excerpt.endIndex != body.endIndex
        self.subject = String(title) + (longSubject ? "…" : "")
        self.body = String(excerpt) + (longBody ? "…" : "")
        shortened = longSubject || longBody
    }
}

struct HistoryInspector<MenuContent: View>: View {
    let path: String
    let row: HistoryEntry
    let head: Bool
    let jump: (String) -> Void
    let fileHistory: (String) -> Void
    let diff: (HistoryFile?, Bool) -> Void
    @ViewBuilder var actions: () -> MenuContent

    @State private var files: [HistoryFile]?
    @State private var detail = ""
    @State private var expanded = false
    @State private var showDetached = false
    @State private var error = ""
    private var commit: HistoryCommit { row.commit }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Commit details").font(.system(size: 15, weight: .semibold))
                Spacer()
                ActionMenu(content: actions) {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.branchyDetail)
                        .frame(width: 30, height: 28).contentShape(Rectangle())
                }
                .fixedSize()
                .accessibilityLabel("Commit actions").help("Commit actions")
            }
            .padding(.horizontal, 16).frame(height: 48)
            .background(Color.branchyPanel)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    details.padding(16)
                    Divider()
                    changes.padding(16)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(Color.branchyCanvas)
        .task(id: commit.id) {
            do {
                async let body = Git.line(
                    ["show", "-s", "--no-show-signature", "--no-notes", "--format=%b", commit.id, "--"], at: path)
                let list = try await HistoryDelta(base: commit.parents.first, target: commit.id).files(at: path)
                let message = try await body
                try Task.checkCancellation()
                detail = message.trimmingCharacters(in: .whitespacesAndNewlines)
                files = list
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    historyCopy(commit.id)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "circle.inset.filled").font(.system(size: 15, weight: .semibold))
                        Text(commit.shortID).monospaced()
                        Image(systemName: "doc.on.doc").font(.caption)
                    }
                }
                .buttonStyle(.plain).modifier(HoverRow())
                .help("Copy full commit SHA").accessibilityLabel("Copy SHA \(commit.id)")
                Spacer()
                if head {
                    Text("HEAD").font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 6).frame(height: 20)
                        .foregroundStyle(Color.branchyCanvas).background(
                            Color.branchyAccent, in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .foregroundStyle(Color.branchyAccent)
            let preview = HistoryMessagePreview(subject: commit.subject, body: detail)
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: expanded ? commit.subject : preview.subject)
                    .font(.system(size: 19, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                if !detail.isEmpty {
                    Text(verbatim: expanded ? detail : preview.body)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if preview.shortened {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Text(expanded ? "Show less" : "Show full message")
                            Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                        }
                        .font(.callout.weight(.medium)).foregroundStyle(Color.branchyAccent)
                        .frame(height: 23).contentShape(Rectangle())
                    }.buttonStyle(.plain).modifier(HoverRow())
                }
            }
            HStack(spacing: 9) {
                Text(initials).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.branchyAccent)
                    .frame(width: 32, height: 32).background(Color.branchyAccent.opacity(0.15), in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: commit.author).fontWeight(.semibold).textSelection(.enabled)
                    Text(commit.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.callout).foregroundStyle(Color.branchyDetail)
                }
            }
            .help(commit.email)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 7) {
                ForEach(row.refs) { ref in
                    GridRow {
                        Text(ref.kind == .tag ? "Tag" : ref.kind == .local ? "Branch" : "Remote")
                            .foregroundStyle(Color.branchyDetail)
                        Label(ref.name, systemImage: ref.kind.icon).foregroundStyle(Color.branchyAccent)
                            .textSelection(.enabled)
                    }
                }
                ForEach(commit.parents, id: \.self) { parent in
                    GridRow {
                        Text("Parent").foregroundStyle(Color.branchyDetail)
                        Button(String(parent.prefix(7))) { jump(parent) }
                            .buttonStyle(.plain).monospaced().foregroundStyle(Color.branchyAccent)
                            .modifier(HoverRow()).help("Go to \(parent)")
                    }
                }
                WorktreeSections(
                    groups: WorktreeGroups(row.worktrees), isExpanded: $showDetached, row: worktree
                )
            }
            .font(.callout)
        }
    }

    private func worktree(_ tree: Checkout) -> some View {
        GridRow {
            Text("Worktree").foregroundStyle(Color.branchyDetail)
            Button {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: tree.path)])
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "folder")
                    Text(verbatim: URL(fileURLWithPath: tree.path).lastPathComponent).lineLimit(1)
                    Image(systemName: "arrow.up.right").font(.caption)
                }
            }
            .buttonStyle(.plain).foregroundStyle(Color.branchyAccent).modifier(HoverRow())
            .help("Reveal \(tree.path) in Finder")
        }
    }

    private var initials: String {
        commit.author.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    @ViewBuilder private var changes: some View {
        if let files {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(files.count == 1 ? "1 file changed" : "\(files.count) files changed").font(.headline)
                    Spacer()
                    Text("+\(files.reduce(0) { $0 + ($1.additions ?? 0) })").foregroundStyle(Color.branchyAccent)
                    Text("−\(files.reduce(0) { $0 + ($1.deletions ?? 0) })").foregroundStyle(Color.branchyDanger)
                }
                .font(.callout.monospacedDigit())
                if commit.parents.count > 1 {
                    Text("Compared with the first parent").foregroundStyle(Color.branchyDetail).font(.callout)
                }
                if !files.isEmpty {
                    Button {
                        diff(nil, false)
                    } label: {
                        Text("View diff").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(BranchyButton())
                    LazyVStack(spacing: 0) {
                        ForEach(files) { file in
                            Button {
                                diff(file, false)
                            } label: {
                                HistoryFileRow(file: file)
                            }
                            .buttonStyle(.plain).modifier(HoverRow())
                            .contextMenu {
                                Button("View diff") { diff(file, false) }
                                Button("File history") { fileHistory(file.path) }
                                Button("Blame") { diff(file, true) }.disabled(file.binary || file.code == "D")
                                Button("Copy path") { historyCopy(file.path) }
                            }
                        }
                    }
                }
            }
        } else if !error.isEmpty {
            Text(verbatim: error).foregroundStyle(.secondary).textSelection(.enabled)
        } else {
            ProgressView("Reading files…").controlSize(.small)
        }
    }
}

struct HistoryFileRow: View {
    let file: HistoryFile
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: file.binary ? "doc.zipper" : "doc.text").foregroundStyle(Color.branchyDetail)
            Text(verbatim: file.displayPath).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            Text(file.code).font(.system(size: 11, weight: .medium, design: .monospaced)).foregroundStyle(statusColor)
        }
        .frame(height: 31).contentShape(Rectangle()).help(file.displayPath)
    }
    private var statusColor: Color {
        switch file.code {
        case "A": .branchyAccent
        case "D": .branchyDanger
        case "R": .purple
        default: .branchyIndigo
        }
    }
}

@MainActor
func historyCopy(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}
