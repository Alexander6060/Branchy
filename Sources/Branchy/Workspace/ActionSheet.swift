import SwiftUI

struct ActionSheet: View {
    @EnvironmentObject var library: Library
    @Environment(\.closeBranchyDialog) private var dismiss
    @State var action: RepoAction
    @FocusState private var nameFocused: Bool
    @State private var preview = ""
    @State private var destinationError: String?
    private var repo: Repository? { library.repositories.first { $0.trees.contains { $0.path == action.path } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text(action.kind == .fromMain ? "New branch from origin/main" : action.kind.rawValue)
                    .font(.system(size: 20, weight: .bold)).tracking(-0.35)
                HStack(spacing: 8) {
                    Label(targetLabel, systemImage: "arrow.triangle.branch")
                        .fontWeight(.medium).foregroundStyle(Color.branchyAccent)
                    if action.kind != .remove {
                        Text((action.path as NSString).abbreviatingWithTildeInPath)
                            .font(.callout).foregroundStyle(Color.branchyDetail).textSelection(.enabled)
                    }
                }.lineLimit(1).truncationMode(.middle).help(action.path)
            }
            if action.kind == .remove { Text(action.path).font(.callout).textSelection(.enabled) }
            if let sha = action.expectedObject {
                Text("Selected commit · " + sha.prefix(12)).font(.caption.monospaced())
            }
            Divider()
            fields
            if action.sendsToRemote {
                if let error = destinationError {
                    Text(error).foregroundStyle(.red)
                } else if let destination = action.reviewedPush, destination.remote == action.remote {
                    Label(destination.label, systemImage: "network").textSelection(.enabled)
                } else {
                    ProgressView("Reading push destination…").controlSize(.small)
                }
            }
            if !preview.isEmpty {
                ScrollView {
                    Text(preview).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 110)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(
                    action.kind == .fromMain ? "Create Branch" : action.kind.rawValue,
                    role: action.kind.destructive ? .destructive : nil
                ) {
                    dismiss()
                    library.perform(action)
                }
                .buttonStyle(BranchyButton(action.kind.destructive ? .destructive : .primary))
                .disabled(!valid)
                .keyboardShortcut(action.kind.destructive ? .none : .defaultAction)
            }
        }
        .textFieldStyle(BranchyField()).buttonStyle(BranchyButton())
        .padding(24).frame(width: 510).background(Color.branchyPanel)
        .onChange(of: action.source) {
            if [.worktree, .branch].contains(action.kind) {
                action.bind(repo?.refs.first { ($0.remote ? $0.id : $0.name) == action.source })
            }
        }
        .task(id: action.remote) {
            guard action.sendsToRemote else { return }
            action.reviewedPush = nil
            destinationError = nil
            do {
                if action.kind == .deleteRemoteBranch { try await action.verifyRemoteDeletion() }
                let target = try await RepoAction.PushDestination(remote: action.remote, at: action.path)
                if !Task.isCancelled { action.reviewedPush = target }
            } catch { if !Task.isCancelled { destinationError = error.localizedDescription } }
        }
        .task(id: action.previewKey) { await loadPreview() }
    }

    private var targetLabel: String {
        switch action.kind {
        case .deleteRemoteBranch: action.remote + "/" + action.source
        case .delete, .rename, .publish, .push: action.source
        default: action.tree.label
        }
    }

    private var valid: Bool {
        if action.sendsToRemote && action.reviewedPush?.remote != action.remote { return false }
        switch action.kind {
        case .fromMain, .branch, .rename, .tag, .restore, .publish, .push: return !action.name.isEmpty
        case .worktree:
            return !action.destination.isEmpty && (!action.name.isEmpty || !action.source.isEmpty || action.option)
        case .move, .remoteURL: return !action.destination.isEmpty
        case .identity, .addRemote: return !action.name.isEmpty && !action.destination.isEmpty
        case .checkout: return !action.option || !action.name.isEmpty
        case .prune: return !action.reviewedPrune.isEmpty
        default: return true
        }
    }

    @ViewBuilder private var fields: some View {
        switch action.kind {
        case .fromMain:
            Text("Fetch the latest origin/main and start an unpublished local branch from that commit.")
                .foregroundStyle(Color.branchyDetail).fixedSize(horizontal: false, vertical: true)
            TextField("New branch name", text: $action.name)
                .focused($nameFocused).onAppear { nameFocused = true }
            Toggle("Switch to the new branch here", isOn: $action.option)
        case .branch, .worktree:
            ActionChoice(
                title: "Start from", values: [""] + (repo?.refs ?? []).map { $0.remote ? $0.id : $0.name },
                selection: $action.source
            ) { value in
                if value.isEmpty { return "HEAD · " + action.tree.label }
                return value.hasPrefix("refs/remotes/") ? "Remote · " + value.dropFirst("refs/remotes/".count) : value
            }
            TextField(action.kind == .branch ? "New branch name" : "New branch name (optional)", text: $action.name)
            if action.kind == .branch {
                Toggle("Switch to the new branch here", isOn: $action.option)
            } else {
                if action.name.isEmpty {
                    Toggle("Check out as detached HEAD", isOn: $action.option)
                    if !action.option {
                        Text("Select an unused local branch or enter a new branch name.").foregroundStyle(.secondary)
                    }
                }
                destination
            }
        case .move: destination
        case .checkout:
            Text("Check out \(action.source) in this folder. Local changes must be committed or stashed first.")
            if action.option { TextField("Local tracking branch", text: $action.name) }
        case .merge:
            Text("Merge \(action.source) into \(action.tree.label).")
            Toggle("Squash changes and leave them staged", isOn: $action.option)
        case .rebase:
            Text(
                "Replay \(action.tree.label) on \(action.source). This rewrites commits. Branchy saves the previous tip in Recovery."
            )
        case .rename, .restore, .tag:
            if !action.source.isEmpty { Text(action.source).lineLimit(3) }
            TextField(action.kind == .tag ? "Tag name" : "New branch name", text: $action.name)
        case .stash:
            TextField("Stash message (optional)", text: $action.name)
            Toggle("Include untracked files", isOn: $action.option)
        case .push, .publish, .pushTag:
            Text("Push \(action.source) to")
            ActionChoice(title: "Remote", values: repo?.remotes ?? [], selection: $action.remote)
            if action.kind != .pushTag { TextField("Remote branch", text: $action.name) }
            if action.kind == .publish {
                Text("This also sets the upstream for \(action.source).").foregroundStyle(.secondary)
            }
        case .addRemote, .remoteURL:
            if action.kind == .addRemote { TextField("Remote name", text: $action.name) } else { Text(action.source) }
            TextField("SSH or HTTPS URL", text: $action.destination)
        case .identity:
            TextField("Author name", text: $action.name)
            TextField("Email", text: $action.destination)
        case .remove:
            Text(
                "Git will delete this worktree folder. Removal stops if there are local or ignored files, or an operation is in progress."
            )
            Text(
                action.tree.detached
                    ? "Branchy will save this detached tip in Recovery." : "The branch stays in the repository.")
        case .prune: Text("Remove stale Git worktree records listed below. Reconnect any external disks first.")
        case .deleteRemoteBranch: Text("Delete \(action.remote)/\(action.source) on the remote for all collaborators?")
        case .delete:
            Text(
                "Delete the local branch \(action.source)? Git will refuse if the branch is still in use or has unmerged commits."
            )
        default: Text(action.kind.rawValue + " " + action.source + "?")
        }
    }

    private var destination: some View {
        HStack {
            TextField("Absolute path for the worktree", text: $action.destination)
            Button("Choose…") {
                let panel = NSSavePanel()
                panel.title = "New worktree location"
                panel.nameFieldStringValue = action.name.replacingOccurrences(of: "/", with: "-")
                if panel.runModal() == .OK, let url = panel.url { action.destination = url.path }
            }
        }
    }

    private func loadPreview() async {
        let args: [String]
        switch action.kind {
        case .prune:
            do {
                action.reviewedPrune = try await action.pruneCandidates()
                preview =
                    action.reviewedPrune.isEmpty
                    ? "No stale worktree records." : action.reviewedPrune.map(\.path).joined(separator: "\n")
            } catch { preview = error.localizedDescription }
            return
        case .merge: args = ["log", "--oneline", "-30", "HEAD..\(action.source)"]
        case .rebase: args = ["log", "--oneline", "-30", "\(action.source)..HEAD"]
        case .publish, .push:
            let target = "refs/remotes/\(action.remote)/\(action.name)"
            let local = "refs/heads/" + action.source
            let range = repo?.refs.contains { $0.id == target } == true ? target + ".." + local : local
            args = ["log", "--oneline", "-30", range, "--"]
        case .identity:
            async let name = Git.line(["config", "user.name"], at: action.path)
            async let email = Git.line(["config", "user.email"], at: action.path)
            let original = (try? await name, try? await email)
            if action.name.isEmpty { action.name = original.0 ?? "" }
            if action.destination.isEmpty { action.destination = original.1 ?? "" }
            return
        default: return
        }
        preview = ""
        let result = try? await Git.run(args, at: action.path)
        if !Task.isCancelled { preview = result ?? "" }
    }
}
