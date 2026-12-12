import SwiftUI

struct HistoryOperationSheet: View {
    @Environment(\.closeBranchyDialog) private var dismiss
    @State var operation: HistoryOperation
    let completion: (String, Bool) -> Void
    @State private var loading = true
    @State private var running = false
    @State private var error = ""
    @State private var preview = ""

    var body: some View {
        let issue = rebaseIssue
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) {
                    Text(operation.kind.rawValue).font(.system(size: 19, weight: .semibold)).fixedSize()
                    Spacer()
                    Label(checkedOutBranch, systemImage: "arrow.triangle.branch")
                        .fontWeight(.medium).foregroundStyle(Color.branchyAccent)
                        .lineLimit(1).truncationMode(.middle).help(checkedOutBranch)
                    if let head = operation.head {
                        Text(head.prefix(7)).monospaced().foregroundStyle(Color.branchyDetail)
                    }
                }
                Text(verbatim: operation.path).textSelection(.enabled).foregroundStyle(Color.branchyDetail)
                    .font(.callout).lineLimit(1).truncationMode(.middle).help(operation.path)
            }
            .padding(.horizontal, 20).padding(.vertical, 15).background(Color.branchyPanel)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Text(operation.commit.shortID).monospaced().foregroundStyle(Color.branchyAccent)
                    Text(verbatim: operation.commit.subject).fontWeight(.semibold).lineLimit(2)
                        .help(operation.commit.subject)
                }
                Text(operation.explanation).fixedSize(horizontal: false, vertical: true)
                if loading {
                    ProgressView("Reading commit range…").controlSize(.small)
                } else if !error.isEmpty {
                    ScrollView {
                        Text(verbatim: error).foregroundStyle(Color.branchyDanger).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.frame(maxHeight: 120)
                } else {
                    controls.disabled(running)
                    if let issue { Text(issue).foregroundStyle(Color.branchyDanger) }
                    if operation.rewrites {
                        Label(
                            "Recovery saves the previous tip. Only committed changes can be restored.",
                            systemImage: "clock.arrow.circlepath"
                        )
                        .font(.callout).foregroundStyle(Color.branchyDetail).fixedSize(
                            horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
            Divider()
            HStack(spacing: 8) {
                if running { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(running)
                Button(operation.kind.rawValue, role: operation.rewrites ? .destructive : nil) { apply() }
                    .buttonStyle(BranchyButton(operation.rewrites ? .destructive : .primary))
                    .disabled(missingName || issue != nil || running || loading || !error.isEmpty)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(width: operation.kind == .rebase ? 690 : 510)
        .background(Color.branchyCanvas)
        .branchyDismissDisabled(running)
        .task { await load() }
    }

    private var checkedOutBranch: String {
        operation.branch == "HEAD" ? "Detached HEAD" : operation.branch
    }

    @ViewBuilder private var controls: some View {
        switch operation.kind {
        case .branch, .tag:
            TextField(operation.kind == .tag ? "Tag name" : "Branch name", text: $operation.name)
                .textFieldStyle(BranchyField())
        case .cherryPick, .revert:
            if operation.commit.parents.count > 1 {
                Text("Mainline parent").font(.callout.weight(.medium)).foregroundStyle(Color.branchyDetail)
                ScrollView(.horizontal) {
                    BranchyOptions(items: Array(1...operation.commit.parents.count), selection: $operation.mainline) {
                        index in
                        "\(index) · \(operation.commit.parents[index - 1].prefix(7))"
                    }
                }.frame(height: 30)
            }
        case .reset:
            HStack {
                Text("Reset mode").font(.callout.weight(.medium)).foregroundStyle(Color.branchyDetail)
                Spacer()
                BranchyOptions(items: HistoryOperation.Reset.allCases, selection: $operation.reset) {
                    $0.rawValue.capitalized
                }
            }
            if !preview.isEmpty {
                Text("Commits leaving this branch").font(.headline)
                ScrollView {
                    Text(verbatim: preview).textSelection(.enabled).font(.system(.callout, design: .monospaced))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 118)
            }
        case .rebase:
            RebaseRows(steps: $operation.steps)
        }
    }

    private var missingName: Bool {
        operation.createsRef && operation.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var rebaseIssue: String? {
        guard operation.kind == .rebase else { return nil }
        do {
            try HistoryStep.validate(operation.steps)
            return nil
        } catch { return error.localizedDescription }
    }

    private func load() async {
        do {
            if let head = operation.head {
                switch operation.kind {
                case .rebase:
                    operation.steps = try await HistoryStep.range(
                        after: operation.commit.id, through: head, at: operation.path)
                case .reset:
                    preview = try await Git.line(
                        [
                            "log", "--oneline", "--no-show-signature",
                            "\(operation.commit.id)..\(head)", "--",
                        ], at: operation.path)
                default: break
                }
            }
        } catch { self.error = error.localizedDescription }
        loading = false
    }

    private func apply() {
        running = true
        Task {
            do {
                let message = try await operation.perform()
                dismiss()
                completion(message, false)
            } catch {
                dismiss()
                completion(error.localizedDescription, true)
            }
        }
    }
}

private struct RebaseRows: View {
    @Binding var steps: [HistoryStep]

    var body: some View {
        List {
            ForEach($steps) { $step in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text(step.id.prefix(7)).monospaced().foregroundStyle(Color.branchyDetail)
                        Text(verbatim: step.subject).strikethrough(step.action == .drop)
                            .lineLimit(1).help(step.subject)
                        Spacer(minLength: 6)
                        Button {
                            shift(step, by: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .disabled(steps.first?.id == step.id).help("Move earlier")
                        .accessibilityLabel("Move \(step.id.prefix(7)) earlier")
                        Button {
                            shift(step, by: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .disabled(steps.last?.id == step.id).help("Move later")
                        .accessibilityLabel("Move \(step.id.prefix(7)) later")
                    }.buttonStyle(BranchyButton(.plain)).controlSize(.small)
                    BranchyOptions(items: HistoryStep.Action.allCases, selection: $step.action) {
                        $0.rawValue.capitalized
                    }.help(step.action.help)
                    if step.action == .reword {
                        CommitMessageField(.summary, text: $step.draft.summary)
                        CommitMessageField(.description, text: $step.draft.details)
                    } else if step.action != .pick {
                        Text(step.action.help).font(.callout).foregroundStyle(
                            step.action == .drop ? Color.branchyDanger : .branchyDetail)
                    }
                }
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .overlay(alignment: .bottom) { Divider() }
            }
            .onMove { offsets, target in steps.move(fromOffsets: offsets, toOffset: target) }
        }
        .listStyle(.plain).scrollContentBackground(.hidden)
        .background(Color.branchyPanel, in: RoundedRectangle(cornerRadius: 8))
        .frame(minHeight: 104, idealHeight: 242, maxHeight: 300)
    }

    private func shift(_ step: HistoryStep, by amount: Int) {
        guard let index = steps.firstIndex(where: { $0.id == step.id }), steps.indices.contains(index + amount) else {
            return
        }
        steps.swapAt(index, index + amount)
    }
}
