import SwiftUI

struct ChangesView: View {
    let path: String
    let branch: String
    let revision: Int
    let onRefresh: () -> Void

    var body: some View {
        ChangesBrowser(path: path, branch: branch, revision: revision, onRefresh: onRefresh)
            .id(Data((path + "\0" + branch).utf8))
    }
}

struct ChangeConfirmation: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    let action: String
    let confirm: () -> Void
}

private struct ChangesBrowser: View {
    let path: String
    let branch: String
    let revision: Int
    let onRefresh: () -> Void

    @State private var snapshot: ChangesSnapshot?
    @State private var selection: Data?
    @State private var localRevision = 0
    @State private var loading = true
    @State private var acceptedRevision: [Int]?
    @State private var busy = false
    @State private var error: String?
    @State private var notice: String?
    @State private var confirmation: ChangeConfirmation?
    @State private var drafts: [Data: ResolutionDraft] = [:]

    private var selected: WorktreeChange? { snapshot?.changes.file(selection) }
    private var refreshID: [Int] { [revision, localRevision] }
    private var refreshing: Bool { busy || loading || acceptedRevision != refreshID }

    var body: some View {
        VStack(spacing: 0) {
            if let error { banner(error) }
            if let snapshot {
                if let operation = snapshot.operation { operationBar(snapshot, operation) }
                HSplitView {
                    VStack(spacing: 0) {
                        files(snapshot)
                        Divider()
                        if snapshot.operation == nil || snapshot.editingCommit {
                            CommitPane(snapshot: snapshot, refreshing: refreshing, confirm: { confirmation = $0 }) {
                                message, amend, sign, clear in
                                perform(
                                    { try await snapshot.commit(message: message, amend: amend, sign: sign) },
                                    success: clear)
                            }
                            .id(snapshot.pending?.amendHead)
                            .disabled(busy)
                            .padding(12)
                            .background(Color.branchyPanel)
                        }
                    }
                    .frame(minWidth: 242, idealWidth: 292, maxWidth: 332)
                    if let file = selected {
                        inspector(snapshot, file)
                            .id(file.id)
                            .frame(minWidth: 310, maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        BranchyEmpty(
                            snapshot.changes.files.isEmpty ? "Working tree clean" : "Select a file",
                            systemImage: snapshot.changes.files.isEmpty ? "checkmark.circle" : "doc.text",
                            description: snapshot.changes.head == nil
                                ? "Add a file to this folder to make your first commit."
                                : "Changes in \(branch) appear here."
                        )
                        .frame(minWidth: 310, maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else if loading {
                ProgressView("Reading changes…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Button("Reload changes") { refresh() }.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.branchyCanvas)
        .task(id: refreshID) { await reload() }
        .branchyDialog(item: $confirmation) { item in
            BranchyConfirmation(
                title: item.title, message: "\(item.message)\n\n\(branch) · \(path)",
                action: item.action, destructive: true, cancel: { confirmation = nil },
                confirm: {
                    guard !refreshing else { return }
                    confirmation = nil
                    item.confirm()
                }
            )
            .disabled(refreshing)
        }
    }

    private func banner(_ message: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.orange)
            ScrollView {
                Text(message).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: message.count > 120 || message.contains("\n") ? 62 : 20)
            Button {
                error = nil
                notice = nil
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(BranchyButton(.plain)).help("Dismiss").accessibilityLabel("Dismiss error")
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Color.orange.opacity(0.08))
    }

    private func operationBar(_ snapshot: ChangesSnapshot, _ operation: PendingOperation) -> some View {
        HStack {
            let conflicts = snapshot.changes.group(.conflicts).count
            let editing = snapshot.editingCommit
            let warning =
                "Git may discard all staged and unstaged changes to tracked files in this worktree, including unrelated edits and conflict resolutions. Save anything you want to keep first."
            Label("\(operation.title) in progress", systemImage: "arrow.triangle.branch")
                .fontWeight(.semibold)
            if conflicts != 0 {
                Text("\(conflicts) unresolved").foregroundStyle(.secondary)
            } else if editing {
                Text("Amend this commit or continue.").foregroundStyle(.secondary)
            }
            Spacer()
            Button("Abort…") {
                confirmation = ChangeConfirmation(
                    title: "Abort \(operation.rawValue)?",
                    message: "Git will try to restore the state before this operation.\n\n" + warning,
                    action: "Abort"
                ) { perform { try await snapshot.perform(.abort) } }
            }.buttonStyle(BranchyButton(.destructive))
            if snapshot.pending?.allowsSkip == true {
                Button("Skip…") {
                    confirmation = ChangeConfirmation(
                        title: "Skip the current commit?",
                        message: "Git will skip this step and proceed to the next commit.\n\n" + warning,
                        action: "Skip"
                    ) { perform { try await snapshot.perform(.skip) } }
                }
            }
            Button("Continue") { perform { try await snapshot.perform(.proceed) } }
                .buttonStyle(BranchyButton(.primary)).disabled(conflicts > 0)
        }
        .disabled(refreshing).padding(.horizontal, 14).padding(.vertical, 9)
        .background(Color.orange.opacity(0.09))
    }

    private func files(_ snapshot: ChangesSnapshot) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Changes").font(.system(size: 15, weight: .semibold))
                Spacer(minLength: 0)
                if busy {
                    ProgressView().controlSize(.small)
                } else if let notice {
                    Text(verbatim: notice).font(.callout).foregroundStyle(Color.branchyAccent)
                        .lineLimit(1).help(notice)
                        .task(id: notice) {
                            do { try await Task.sleep(for: .seconds(5)) } catch { return }
                            self.notice = nil
                        }
                }
                Button {
                    refresh()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(BranchyButton(.plain)).help("Refresh working tree")
                .accessibilityLabel("Refresh working tree").disabled(refreshing)
            }
            .padding(.leading, 14).padding(.trailing, 8).frame(height: 48)
            .background(Color.branchyPanel)
            Divider()
            BranchySelectionList(
                ids: ChangeGroup.allCases.flatMap { snapshot.changes.group($0).map(\.id) }, selection: $selection
            ) {
                ForEach(ChangeGroup.allCases, id: \.self) { group in
                    let files = snapshot.changes.group(group)
                    if !files.isEmpty {
                        Section {
                            ForEach(files) { file in
                                fileRow(file, snapshot: snapshot)
                                    .id(file.id)
                            }
                        } header: {
                            HStack {
                                Text(group.rawValue).fontWeight(.semibold)
                                Text(files.count, format: .number).monospacedDigit()
                                Spacer()
                                if group != .conflicts {
                                    Button(group == .staged ? "Unstage all" : "Stage all") {
                                        perform { try await snapshot.toggle(files) }
                                    }
                                    .buttonStyle(BranchyButton(.plain)).controlSize(.small).help(
                                        "Apply to all \(group.rawValue.lowercased()) files"
                                    )
                                    .disabled(refreshing)
                                }
                            }
                            .textCase(nil).font(.callout).foregroundStyle(Color.branchyDetail)
                            .frame(height: 33).padding(.horizontal, 6).background(Color.branchyCanvas)
                        }
                    }
                }
            }
            .overlay {
                if snapshot.changes.files.isEmpty { Text("No changes").foregroundStyle(Color.branchyDetail) }
            }
        }
    }

    private func fileRow(_ file: WorktreeChange, snapshot: ChangesSnapshot) -> some View {
        HStack(spacing: 8) {
            Button {
                selection = file.id
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: file.group == .conflicts ? "exclamationmark.triangle" : "doc.text")
                        .foregroundStyle(Color.branchyDetail)
                    Text(verbatim: file.displayPath).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(file.code)
                        .font(.system(.caption, design: .monospaced, weight: .semibold))
                        .foregroundStyle(statusColor(file))
                        .accessibilityLabel(file.status)
                }.frame(height: 29).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selection == file.id ? .isSelected : [])
            if file.group != .conflicts {
                Button {
                    perform { try await snapshot.toggle([file]) }
                } label: {
                    Image(systemName: file.group == .staged ? "minus.circle" : "plus.circle")
                }
                .buttonStyle(BranchyButton(.plain)).controlSize(.small).disabled(refreshing)
                .accessibilityLabel(file.group == .staged ? "Unstage file" : "Stage file")
            }
        }
        .padding(.leading, 6).frame(height: 29)
        .modifier(HoverRow(selected: selection == file.id))
        .help("\(file.status) · \(file.displayPath)")
        .accessibilityActions { stageAction(file, snapshot: snapshot) }
        .contextMenu {
            stageAction(file, snapshot: snapshot)
            fileActions(file, snapshot: snapshot)
        }
    }

    @ViewBuilder private func stageAction(_ file: WorktreeChange, snapshot: ChangesSnapshot) -> some View {
        if file.group != .conflicts {
            Button(file.group == .staged ? "Unstage file" : "Stage file") {
                perform { try await snapshot.toggle([file]) }
            }.disabled(refreshing)
        }
    }

    private func statusColor(_ file: WorktreeChange) -> Color {
        if file.group == .conflicts { return .orange }
        if file.code == "D" { return .branchyDanger }
        return file.code == "M" ? .branchyIndigo : .branchyAccent
    }

    @ViewBuilder private func fileActions(_ file: WorktreeChange, snapshot: ChangesSnapshot) -> some View {
        Button("Show in Finder", systemImage: "folder") {
            if let url = try? file.localURL(at: path) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }.help("Show in Finder")
        Button("Copy relative path", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(file.path, forType: .string)
        }.help("Copy relative path")
        if file.canDiscard {
            Divider()
            Button("Discard unstaged changes…", systemImage: "arrow.uturn.backward", role: .destructive) {
                confirmation = ChangeConfirmation(
                    title: "Discard unstaged changes?",
                    message: "Replace \(file.path) with the staged version. Your unstaged edits cannot be recovered.",
                    action: "Discard"
                ) { perform { try await snapshot.discard(file) } }
            }.disabled(refreshing).help("Discard unstaged changes…")
        }
    }

    private func inspector(_ snapshot: ChangesSnapshot, _ file: WorktreeChange) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 9) {
                Image(systemName: "doc.text").foregroundStyle(Color.branchyDetail)
                Text(verbatim: file.displayPath).lineLimit(1).truncationMode(.middle)
                    .fontWeight(.semibold).help(file.displayPath)
                Spacer(minLength: 0)
                if file.group != .conflicts {
                    Button(file.group == .staged ? "Unstage file" : "Stage file") {
                        perform { try await snapshot.toggle([file]) }
                    }
                    .buttonStyle(BranchyButton()).disabled(refreshing)
                }
                HStack(spacing: 2) {
                    fileActions(file, snapshot: snapshot)
                }
                .labelStyle(.iconOnly).buttonStyle(BranchyButton(.plain)).controlSize(.small)
                .frame(height: 25).fixedSize(horizontal: true, vertical: false)
            }
            .frame(height: 48).padding(.horizontal, 14)
            .background(Color.branchyPanel)
            Divider()
            if file.group == .conflicts {
                ConflictInspector(
                    file: file, snapshot: snapshot, refreshing: refreshing, draft: $drafts[file.id],
                    confirm: { confirmation = $0 }
                ) { choice in
                    perform({ try await snapshot.resolve(file, with: choice) }, success: { drafts[file.id] = nil })
                }
                .disabled(busy)
            } else {
                ChangeInspector(
                    file: file, path: path, snapshotID: snapshot.id, head: snapshot.changes.head, refreshing: refreshing
                ) {
                    text, hunk, line in
                    perform { try await snapshot.apply(file, text: text, hunk: hunk, line: line) }
                }
            }
        }
    }

    private func refresh() {
        localRevision += 1
        onRefresh()
    }

    private func reload() async {
        loading = true
        do {
            let next = try await ChangesSnapshot.read(at: path)
            guard !Task.isCancelled else { return }
            guard next.changes.branch.utf8.elementsEqual(branch.utf8) else { throw ChangeFailure.stale }
            let nextSelection = next.changes.selection(after: selected)
            if snapshot == nil { error = nil }
            snapshot = next
            acceptedRevision = refreshID
            if selection != nextSelection { selection = nextSelection }
        } catch {
            guard !Task.isCancelled else { return }
            snapshot = nil
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func perform(_ work: @escaping () async throws -> String, success: @escaping () -> Void = {}) {
        guard !refreshing else { return }
        busy = true
        notice = nil
        error = nil
        Task {
            do {
                notice = try await work()
                success()
            } catch { self.error = error.localizedDescription }
            busy = false
            refresh()
        }
    }
}
