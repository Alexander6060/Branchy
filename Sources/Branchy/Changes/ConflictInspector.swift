import SwiftUI

struct ConflictIdentity: Equatable {
    let fileID: Data
    let head: String?
    let blobs: [String]
    let pending: PendingOperation.State?

    init(file: WorktreeChange, snapshot: ChangesSnapshot) {
        fileID = file.id
        head = snapshot.changes.head
        blobs = file.blobs
        pending = snapshot.pending
    }
}

struct ConflictPreview {
    let snapshotID: UUID
    let identity: ConflictIdentity
    let titles: [String]
    let sides: [ChangeContent]
    let working: ChangeContent

    func matches(_ file: WorktreeChange, snapshot: ChangesSnapshot) -> Bool {
        snapshotID == snapshot.id && identity == ConflictIdentity(file: file, snapshot: snapshot)
    }

    static func read(file: WorktreeChange, snapshot: ChangesSnapshot) async throws -> Self {
        guard snapshot.changes.files.contains(file), file.group == .conflicts else { throw ChangeFailure.stale }
        let root = snapshot.path
        let identity = ConflictIdentity(file: file, snapshot: snapshot)
        async let base = file.sideContent(1, at: root)
        async let ours = file.sideContent(2, at: root)
        async let theirs = file.sideContent(3, at: root)
        func title(_ oid: String?, fallback: String, suffix: String = "") async -> String {
            guard let oid, [40, 64].contains(oid.count), oid.allSatisfy(\.isHexDigit) else { return fallback }
            return (try? await Git.line(["log", "-1", "--format=%h · %s", oid + suffix], at: root))
                ?? String(oid.prefix(10))
        }
        let current = await title(identity.head, fallback: "HEAD")
        let incoming = await title(
            identity.pending?.target, fallback: "Incoming changes",
            suffix: snapshot.operation == .revert ? "^" : "")
        let contents = try await [base, ours, theirs]
        return try Self(
            snapshotID: snapshot.id, identity: identity, titles: ["Common ancestor", current, incoming],
            sides: contents, working: file.workingContent(at: root))
    }
}

struct ResolutionDraft: Equatable {
    let identity: ConflictIdentity
    let original: String
    var result: String
}

struct ConflictInspector: View {
    let file: WorktreeChange
    let snapshot: ChangesSnapshot
    let refreshing: Bool
    @Binding var draft: ResolutionDraft?
    let confirm: (ChangeConfirmation) -> Void
    let resolve: (Resolution) -> Void

    @State private var stage = 2
    @State private var preview: ConflictPreview?
    @State private var error: String?

    private var identity: ConflictIdentity { ConflictIdentity(file: file, snapshot: snapshot) }
    private var ready: Bool { !refreshing && preview?.matches(file, snapshot: snapshot) == true }
    private var rebasing: Bool { snapshot.operation == .rebase }
    private var changed: Bool {
        guard let draft else { return false }
        return !draft.original.utf8.elementsEqual(draft.result.utf8)
    }
    private var stale: Bool {
        guard let draft else { return false }
        guard draft.identity == identity, case .text(let disk) = preview?.working else { return true }
        return !draft.original.utf8.elementsEqual(disk.utf8)
    }

    var body: some View {
        VStack(spacing: 0) {
            if file.submodule {
                BranchyEmpty(
                    "Submodule conflict", systemImage: "folder",
                    description: "Resolve the submodule pointer in Terminal, then refresh.")
            } else if let error {
                BranchyEmpty(
                    "Couldn’t read conflict", systemImage: "exclamationmark.triangle", description: error)
            } else if let preview, preview.identity == identity {
                let working = preview.working
                let markers = draft.map { ChangesSnapshot.hasMarkers($0.result) } ?? false
                let sides = preview.sides
                let titles = preview.titles
                VSplitView {
                    VStack(spacing: 0) {
                        HStack {
                            BranchyOptions(items: [1, 2, 3], selection: $stage) { side in
                                switch side {
                                case 1: "Base"
                                case 2: rebasing ? "Rebased HEAD" : "Current"
                                default: rebasing ? "Replaying" : "Incoming"
                                }
                            }
                            .accessibilityLabel("Compare versions")
                            Spacer(minLength: 4)
                            if stage != 1 {
                                Button(sides[stage - 1] == .missing ? "Delete file…" : "Use version…") {
                                    choose(stage)
                                }
                                .buttonStyle(BranchyButton())
                            }
                        }
                        .disabled(!ready).controlSize(.small)
                        .padding(.horizontal, 12).frame(height: 38)
                        Text(verbatim: titles[stage - 1])
                            .foregroundStyle(Color.branchyDetail).font(.callout).lineLimit(1).help(titles[stage - 1])
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12).padding(.bottom, 9)
                        Divider()
                        content(sides[stage - 1])
                    }
                    .frame(minHeight: 110)
                    VStack(spacing: 0) {
                        HStack {
                            Text("Result").fontWeight(.semibold)
                            if changed { Text("Edited").foregroundStyle(.secondary) }
                            Spacer()
                            if stale {
                                Button("Reload from disk…") {
                                    confirm(
                                        ChangeConfirmation(
                                            title: "Replace your resolution draft?",
                                            message: "Discard the edits in Branchy and reload \(file.path) from disk.",
                                            action: "Reload"
                                        ) { updateDraft(working) })
                                }
                            } else if changed, let draft {
                                Button("Save and stage") {
                                    resolve(.edited(original: draft.original, result: draft.result))
                                }
                                .buttonStyle(BranchyButton(.primary)).disabled(markers)
                            } else {
                                Button("Mark resolved") { resolve(.workingFile) }
                                    .buttonStyle(BranchyButton())
                                    .disabled(markers)
                                    .help("Stage the current working file, including edits from another editor")
                            }
                        }
                        .disabled(!ready).controlSize(.small).padding(.horizontal, 12).frame(height: 38)
                        if stale {
                            Text("The file changed outside Branchy. Copy your edits before reloading.")
                                .foregroundStyle(.orange).font(.callout).padding(.horizontal, 12).padding(.bottom, 8)
                        } else if markers {
                            Label(
                                "Remove conflict markers in Result or choose a version.",
                                systemImage: "exclamationmark.triangle"
                            )
                            .font(.callout).foregroundStyle(Color.branchyDetail)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(
                                .bottom, 8)
                        }
                        Divider()
                        if draft != nil {
                            TextEditor(text: Binding(get: { draft?.result ?? "" }, set: { draft?.result = $0 }))
                                .font(.system(size: 12, design: .monospaced))
                                .accessibilityLabel("Resolved contents")
                                .scrollContentBackground(.hidden)
                                .padding(6).background(Color.branchyCanvas)
                        } else {
                            content(working)
                        }
                    }
                    .frame(minHeight: 110)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: snapshot.id) { await load() }
    }

    @ViewBuilder private func content(_ value: ChangeContent) -> some View {
        if case .text(let text) = value {
            GeometryReader { area in
                ScrollView([.horizontal, .vertical]) {
                    Text(verbatim: text)
                        .font(.system(size: 12, design: .monospaced))
                        .textSelection(.enabled).padding(12)
                        .frame(minWidth: area.size.width, minHeight: area.size.height, alignment: .topLeading)
                }
            }
            .background(Color.branchyCanvas)
        } else {
            Text(value.explanation).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func choose(_ stage: Int) {
        guard ready, let preview else { return }
        let deleting = preview.sides[stage - 1] == .missing
        let choice = deleting ? "Delete" : "Replace"
        let detail = deleting ? "The selected side deleted this file." : preview.titles[stage - 1]
        confirm(
            ChangeConfirmation(
                title: "\(choice) \(file.path)?",
                message: "\(detail)\nThis will overwrite local edits to this file and stage the resolution.",
                action: choice
            ) { resolve(.side(stage)) })
    }

    private func updateDraft(_ file: ChangeContent) {
        if case .text(let text) = file {
            draft = ResolutionDraft(identity: identity, original: text, result: text)
        } else {
            draft = nil
        }
    }

    private func load() async {
        guard !file.submodule else { return }
        do {
            let next = try await ConflictPreview.read(file: file, snapshot: snapshot)
            guard !Task.isCancelled else { return }
            preview = next
            if !changed { updateDraft(next.working) }
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}
