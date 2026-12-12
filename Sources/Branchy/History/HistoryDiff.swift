import SwiftUI

struct HistoryDiff: View {
    let path: String
    let row: HistoryEntry
    let tips: HistoryTips
    let compare: Bool
    let fileHistory: (String) -> Void
    @State var selected: Data?
    @State var blame: Bool

    @Environment(\.closeBranchyDialog) private var dismiss
    @State private var choosingRef = false
    @State private var comparison = "HEAD"
    @State private var mergeBase = false
    @State private var delta: HistoryDelta?
    @State private var files = [HistoryFile]()
    @State private var ignoreWhitespace = false
    @State private var error = ""
    @State private var loading = true
    @State private var sequence = 0
    private var commit: HistoryCommit { row.commit }
    private var file: HistoryFile? { files.first { $0.id == selected } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if !error.isEmpty {
                BranchyEmpty(
                    "Can’t load comparison", systemImage: "exclamationmark.triangle", description: error)
            } else if loading {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if files.isEmpty {
                BranchyEmpty("No file changes", systemImage: "doc.on.doc")
            } else if let delta {
                HSplitView {
                    HistoryFileList(files: files, selected: $selected)
                        .frame(minWidth: 160, idealWidth: 224, maxWidth: 320)
                    VStack(spacing: 0) {
                        if let file {
                            toolbar(file, delta: delta)
                            Divider()
                            HistoryPreview(
                                path: path, delta: delta, file: file,
                                blame: blame && file.code != "D", ignoreWhitespace: ignoreWhitespace
                            )
                            .id(file.id)
                        } else {
                            BranchyEmpty("Select a file", systemImage: "doc.text")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .id(delta)
            }
        }
        .frame(minWidth: 800, idealWidth: 1020, maxWidth: 1200, minHeight: 440, idealHeight: 620, maxHeight: 720)
        .background(Color.branchyCanvas)
        .task(id: sequence) { await load() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Text(compare ? "Compare from" : "Changes in").font(.system(size: 15, weight: .semibold))
                Text(commit.shortID).monospaced().foregroundStyle(Color.branchyAccent)
            }.fixedSize()
            if compare {
                TextField("Branch, tag or SHA", text: $comparison).textFieldStyle(BranchyField())
                    .onSubmit { sequence += 1 }
                Button {
                    choosingRef.toggle()
                } label: {
                    Image(systemName: "scope")
                }
                .help("Choose a branch or tag").accessibilityLabel("Choose comparison target")
                .popover(isPresented: $choosingRef) {
                    HistoryReferences(tips: tips, selection: comparison, includeAll: false) { id in
                        comparison = id
                        choosingRef = false
                        sequence += 1
                    }
                }
                Toggle("From merge base", isOn: $mergeBase).fixedSize()
                Button("Compare") { sequence += 1 }.buttonStyle(BranchyButton(.primary))
                    .disabled(comparison.isEmpty || loading)
            } else {
                Text(verbatim: commit.subject).foregroundStyle(Color.branchyDetail).lineLimit(1)
                Spacer(minLength: 0)
            }
            Button("Done", action: dismiss).keyboardShortcut(.cancelAction)
        }
        .buttonStyle(BranchyButton()).padding(.horizontal, 16).frame(height: 58)
        .background(Color.branchyPanel)
    }

    private func toolbar(_ file: HistoryFile, delta: HistoryDelta) -> some View {
        HStack(spacing: 8) {
            Text((delta.base.map { String($0.prefix(7)) } ?? "Root") + " → " + delta.target.prefix(7))
                .monospaced().foregroundStyle(Color.branchyDetail).font(.callout).lineLimit(1)
            Spacer(minLength: 0)
            Button("File history") {
                dismiss()
                fileHistory(file.path)
            }
            Toggle("Blame", isOn: $blame).disabled(file.code == "D" || file.binary)
            Toggle("Ignore whitespace", isOn: $ignoreWhitespace)
        }
        .buttonStyle(BranchyButton()).controlSize(.small).font(.callout)
        .padding(10)
    }

    private func load() async {
        loading = true
        error = ""
        do {
            var range = HistoryDelta(base: commit.parents.first, target: commit.id)
            if compare {
                let useMergeBase = mergeBase
                let target = try await HistoryTips.resolve(comparison, at: path)
                var base = commit.id
                if useMergeBase { base = try await Git.line(["merge-base", commit.id, target], at: path) }
                range = HistoryDelta(base: base, target: target)
            }
            let list = try await range.files(at: path)
            try Task.checkCancellation()
            if !list.contains(where: { $0.id == selected }) { selected = list.first?.id }
            files = list
            delta = range
            loading = false
        } catch {
            if !Task.isCancelled {
                self.error = error.localizedDescription
                loading = false
            }
        }
    }
}

private struct HistoryFileList: View {
    let files: [HistoryFile]
    @Binding var selected: Data?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(files.count == 1 ? "1 file" : "\(files.count) files")
                .font(.callout.weight(.semibold)).foregroundStyle(Color.branchyDetail)
                .padding(.horizontal, 14).frame(height: 45)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(files) { file in
                            Button {
                                selected = file.id
                                focused = true
                            } label: {
                                HistoryFileRow(file: file).padding(.horizontal, 7).contentShape(Rectangle())
                            }.buttonStyle(.plain).modifier(HoverRow(selected: file.id == selected))
                                .accessibilityAddTraits(file.id == selected ? .isSelected : [])
                        }
                    }.padding(7)
                }
                .focusable().focusEffectDisabled().focused($focused)
                .overlay {
                    if focused {
                        RoundedRectangle(cornerRadius: 7).strokeBorder(Color.branchyAccent)
                            .padding(2).allowsHitTesting(false)
                    }
                }
                .onKeyPress(.upArrow) { shift(-1) }
                .onKeyPress(.downArrow) { shift(1) }
                .onChange(of: selected, initial: true) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
            }
        }.background(Color.branchyPanel)
    }

    private func shift(_ direction: Int) -> KeyPress.Result {
        guard let current = files.firstIndex(where: { $0.id == selected }),
            files.indices.contains(current + direction)
        else { return .ignored }
        selected = files[current + direction].id
        return .handled
    }
}

private struct HistoryPreview: View {
    let path: String
    let delta: HistoryDelta
    let file: HistoryFile
    let blame: Bool
    let ignoreWhitespace: Bool
    @State private var full = false
    @State private var text: String?
    @State private var truncated = false
    @State private var error = ""

    var body: some View {
        VStack {
            if file.binary {
                BranchyEmpty(
                    "Binary file", systemImage: "doc.zipper",
                    description: "Git has no text preview for this file.")
            } else if file.large && !full {
                BranchyEmpty(
                    "Large diff", systemImage: "doc.text", description: "This change has more than 2,500 lines."
                )
                .fixedSize(horizontal: false, vertical: true)
                Button("Load preview") { full = true }.buttonStyle(BranchyButton())
            } else if !error.isEmpty {
                BranchyEmpty(
                    "Can’t read file", systemImage: "exclamationmark.triangle", description: error)
            } else if let text {
                if truncated { Button("Load the complete file") { full = true } }
                if text.isEmpty {
                    BranchyEmpty("No visible changes", systemImage: "doc.text")
                } else if blame {
                    ScrollView([.horizontal, .vertical]) {
                        Text(verbatim: text).textSelection(.enabled).font(.system(.callout, design: .monospaced))
                            .padding()
                    }
                } else {
                    PatchView(text: text)
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: [blame, ignoreWhitespace, full]) {
            guard !file.binary, !file.large || full else { return }
            text = nil
            error = ""
            do {
                let loaded = try await delta.preview(
                    file, at: path, style: blame ? .blame : .unified,
                    ignoreSpaces: ignoreWhitespace, full: full)
                try Task.checkCancellation()
                text = loaded.text
                truncated = loaded.truncated
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
