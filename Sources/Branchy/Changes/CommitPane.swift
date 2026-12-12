import SwiftUI

struct CommitMetadata {
    let snapshotID: UUID
    let head: String?
    let identity: String
    let message: String?

    func matches(_ snapshot: ChangesSnapshot) -> Bool {
        snapshotID == snapshot.id && head == snapshot.changes.head
    }

    static func read(for snapshot: ChangesSnapshot) async -> Self {
        async let ident = try? Git.line(["var", "GIT_AUTHOR_IDENT"], at: snapshot.path)
        let head = snapshot.changes.head
        var message: String?
        if let head {
            message = try? await Git.line(
                ["log", "-1", "--no-show-signature", "--no-notes", "--format=%B", head], at: snapshot.path)
            if message?.last?.isNewline == true { message?.removeLast() }
        }
        let identity = await ident.flatMap { value in value.lastIndex(of: ">").map { String(value[...$0]) } } ?? ""
        return Self(snapshotID: snapshot.id, head: head, identity: identity, message: message)
    }
}

struct CommitPane: View {
    let snapshot: ChangesSnapshot
    let refreshing: Bool
    let confirm: (ChangeConfirmation) -> Void
    let submit: (String, Bool, Bool, @escaping () -> Void) -> Void

    @AppStorage private var summary: String
    @AppStorage private var details: String
    @State private var amend = false
    @State private var amendment = CommitMessage(summary: "", details: "")
    @State private var sign = false
    @State private var metadata: CommitMetadata?
    @State private var previousHead: String?

    init(
        snapshot: ChangesSnapshot, refreshing: Bool, confirm: @escaping (ChangeConfirmation) -> Void,
        submit: @escaping (String, Bool, Bool, @escaping () -> Void) -> Void
    ) {
        self.snapshot = snapshot
        self.refreshing = refreshing
        self.confirm = confirm
        self.submit = submit
        let key = "commit." + Data(snapshot.path.utf8).base64EncodedString()
        _summary = AppStorage(wrappedValue: "", key + ".summary")
        _details = AppStorage(wrappedValue: "", key + ".body")
    }

    private var editing: Bool { snapshot.editingCommit }
    private var ready: Bool { !refreshing && metadata?.matches(snapshot) == true }
    private var identity: String { metadata?.identity ?? "" }
    private var staged: Int { snapshot.changes.group(.staged).count }
    private var draft: CommitMessage { amend ? amendment : CommitMessage(summary: summary, details: details) }
    private var allowed: Bool {
        ready && draft.isValid
            && snapshot.changes.group(.conflicts).isEmpty
            && (amend ? previousHead == snapshot.changes.head && previousHead != nil : staged > 0 && !editing)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                metadata == nil ? "Reading identity…" : identity.isEmpty ? "Commit identity unavailable" : identity,
                systemImage: "person.crop.circle"
            )
            .lineLimit(1).truncationMode(.middle)
            .foregroundStyle(Color.branchyDetail).font(.callout).help(identity)
            CommitMessageField(.summary, text: amend ? $amendment.summary : $summary)
            CommitMessageField(.description, text: amend ? $amendment.details : $details)
            HStack(spacing: 16) {
                Toggle("Amend", isOn: $amend)
                    .disabled(!ready || editing || (!amend && metadata?.message == nil))
                    .help("Replace the last commit, keeping a recovery reference")
                Toggle("Sign", isOn: $sign)
                    .help("Request a signature using Git’s configured key. When off, Git’s own signing settings apply.")
            }
            if amend && previousHead != snapshot.changes.head {
                Text("HEAD changed. Turn Amend off and back on to review the latest commit.")
                    .font(.callout).foregroundStyle(.orange)
            }
            let title = amend ? "Amend" : "Commit"
            let count = staged == 0 && amend ? "message" : "\(staged) \(staged == 1 ? "file" : "files")"
            Button(action: requestCommit) {
                Text("\(title) \(count) to \(snapshot.changes.branch)")
                    .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity)
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(BranchyButton(.primary))
            .help("Commit only staged changes to \(snapshot.changes.branch) · \(snapshot.path)")
            .disabled(!allowed)
        }
        .task(id: snapshot.id) {
            let current = await CommitMetadata.read(for: snapshot)
            guard !Task.isCancelled else { return }
            metadata = current
            if editing, !amend, current.message != nil { amend = true }
        }
        .onChange(of: amend) { _, active in
            if active { beginAmend() }
        }
    }

    private func beginAmend() {
        guard let metadata, metadata.matches(snapshot), previousHead != metadata.head,
            let lastMessage = metadata.message
        else { return }
        amendment = CommitMessage(parsing: lastMessage)
        previousHead = metadata.head
    }

    private func requestCommit() {
        guard allowed else { return }
        let message = draft.text
        let currentAmend = amend
        let currentSign = sign
        let commit = {
            submit(message, currentAmend, currentSign) {
                if currentAmend {
                    amend = false
                } else if message.utf8.elementsEqual(draft.text.utf8) {
                    summary = ""
                    details = ""
                }
            }
        }
        let detached = snapshot.changes.branch == "HEAD" && !editing
        if amend || detached {
            var warnings = [String]()
            if amend {
                let sha = String((snapshot.changes.head ?? "").prefix(10))
                warnings.append(
                    "Replace \(sha) with the new message and all staged changes. Branchy will save the old commit under refs/branchy/recovery."
                )
            }
            if detached {
                warnings.append("HEAD is detached. Create a branch before switching away to keep this commit.")
            }
            confirm(
                ChangeConfirmation(
                    title: amend ? "Amend the last commit?" : "Commit on detached HEAD?",
                    message: warnings.joined(separator: "\n\n"),
                    action: amend ? "Amend" : "Commit", confirm: commit))
        } else {
            commit()
        }
    }
}
