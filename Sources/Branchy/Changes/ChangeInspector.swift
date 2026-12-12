import SwiftUI

struct ChangeInspector: View {
    let file: WorktreeChange
    let path: String
    let snapshotID: UUID
    let head: String?
    let refreshing: Bool
    let apply: (String, Int, Int?) -> Void

    private enum Tab: String, CaseIterable {
        case diff = "Diff"
        case history = "File history"
        case blame = "Blame"
    }
    private struct Request: Equatable {
        let snapshot: UUID
        let tab: Tab
        let expanded: Bool
    }
    private var request: Request { Request(snapshot: snapshotID, tab: tab, expanded: expanded) }
    @State private var accepted: Request?
    @State private var tab = Tab.diff
    @State private var loaded: ChangeContent?
    @State private var expanded = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            if file.group != .untracked && !file.submodule {
                HStack {
                    BranchyOptions(items: Tab.allCases, selection: $tab, title: \.rawValue)
                        .accessibilityLabel("File view")
                    Spacer(minLength: 0)
                    Text(file.group.rawValue).foregroundStyle(Color.branchyDetail).font(.callout).lineLimit(1)
                }
                .padding(.horizontal, 12).frame(height: 36)
                Divider()
            }
            Group {
                if tab == .history {
                    let query = FileHistory(path: path, file: file.source ?? file.path, head: head)
                    FileLog(query: query).id(query)
                } else if let error {
                    BranchyEmpty("Couldn’t load file", systemImage: "doc.badge.ellipsis", description: error)
                } else if let loaded {
                    switch loaded {
                    case .text(let text):
                        if tab == .diff {
                            let action = file.group == .staged ? "Unstage" : "Stage"
                            PatchView(
                                text: text, omitFileTitle: true, actionName: file.canSplit ? action : nil,
                                applyingDisabled: refreshing || accepted != request,
                                apply: { hunk, line in apply(text, hunk, line) }
                            )
                        } else {
                            ScrollView([.horizontal, .vertical]) {
                                VStack(alignment: .leading) {
                                    Text(verbatim: text).font(.system(size: 12, design: .monospaced)).textSelection(
                                        .enabled)
                                    if !expanded && text.utf8.filter({ $0 == 10 }).count >= 1_500 {
                                        Button("Load all lines") { expanded = true }
                                    }
                                }
                                .padding(12)
                            }
                        }
                    default:
                        VStack(spacing: 8) {
                            BranchyEmpty(loaded.explanation, systemImage: "doc")
                                .fixedSize(horizontal: false, vertical: true)
                            if loaded == .tooLarge { Button("Load full file") { expanded = true } }
                        }
                    }
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: tab) {
            expanded = false
            loaded = nil
            error = nil
        }
        .task(id: request) { await load() }
    }

    private func load() async {
        do {
            let result: ChangeContent
            switch tab {
            case .diff:
                result = try await file.preview(at: path, allowLarge: expanded)
            case .history: return
            case .blame:
                var args = ["--literal-pathspecs", "blame", "--date=short", "--abbrev=9"]
                if !expanded { args += ["-L", "1,+1500"] }
                if file.code == "D" || file.source != nil { args += ["HEAD"] }
                let output = try await Git.run(args + ["--", file.source ?? file.path], at: path)
                result = output.contains("\0") || output.contains("\u{fffd}") ? .binary : .text(output)
            }
            guard !Task.isCancelled else { return }
            accepted = request
            loaded = result
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

// --skip skips rename traversal. Remember the file's name at each commit and
// request that exact revision so moving HEAD cannot change the displayed patch.
struct FileHistory: Hashable {
    let path: String
    let file: String
    let head: String?

    struct Revision: Identifiable, Hashable {
        let id: String
        let date: String
        let author: String
        let subject: String
        let name: String
    }

    private func log(_ options: [String], revision: String, name: String) async throws -> String {
        let args = ["--literal-pathspecs", "log", "--follow", "--no-show-signature", "--no-notes", "--no-color"]
        return try await Git.run(args + options + [revision, "--", name], at: path)
    }

    func commits(expanded: Bool) async throws -> [Revision] {
        guard let head else { return [] }
        let options = ["--name-only", "-z", "--format=%H%x00%as%x00%an%x00%s"] + (expanded ? [] : ["-100"])
        let text = try await log(options, revision: head, name: file)
        var fields = text.split(separator: "\0", omittingEmptySubsequences: false).makeIterator()
        var result = [Revision]()
        while let id = fields.next(), !id.isEmpty {
            guard let date = fields.next(), let author = fields.next(), let subject = fields.next(),
                let path = fields.next(), path.first == "\n", !path.contains("\u{fffd}")
            else { throw BranchyError("Git returned an incomplete file history.") }
            result.append(
                Revision(
                    id: String(id), date: String(date), author: String(author), subject: String(subject),
                    name: String(path.dropFirst())))
        }
        return result
    }

    func patch(for revision: Revision) async throws -> String {
        let result = try await log(
            ["--patch", "-1", "--format=%H%x00", "--no-ext-diff", "--no-textconv"],
            revision: revision.id, name: revision.name)
        guard result.hasPrefix(revision.id + "\0") else { throw ChangeFailure.stale }
        return String(result.dropFirst(revision.id.count + 1).drop(while: \.isNewline))
    }
}

private struct FileLog: View {
    let query: FileHistory
    @State private var expanded = false
    @State private var commits: [FileHistory.Revision]?
    @State private var selection: FileHistory.Revision?
    @State private var patch: String?
    @State private var error: String?

    var body: some View {
        VSplitView {
            BranchySelectionList(ids: commits ?? [], selection: $selection) {
                ForEach(commits ?? []) { entry in
                    Button {
                        selection = entry
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: entry.subject).lineLimit(1)
                            HStack {
                                Text(entry.id.prefix(7)).monospaced()
                                Text(entry.author).lineLimit(1)
                                Spacer()
                                Text(entry.date)
                            }.font(.caption).foregroundStyle(Color.branchyDetail)
                        }
                        .padding(.vertical, 6).padding(.horizontal, 9)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .modifier(HoverRow(selected: selection == entry))
                        .accessibilityAddTraits(selection == entry ? .isSelected : [])
                        .id(entry)
                }
                if !expanded && commits?.count == 100 {
                    Button("Load full history") { expanded = true }
                }
            }
            .frame(minHeight: 88, idealHeight: 180)
            Group {
                if let error {
                    Text(error).textSelection(.enabled)
                } else if let patch {
                    PatchView(text: patch)
                } else if commits?.isEmpty == true {
                    BranchyEmpty("No committed history", systemImage: "clock")
                } else if selection == nil && commits != nil {
                    Text("Select a commit").foregroundStyle(Color.branchyDetail)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 130, maxHeight: .infinity)
        }
        .task(id: expanded) {
            do {
                let list = try await query.commits(expanded: expanded)
                try Task.checkCancellation()
                commits = list
                if selection == nil { selection = list.first }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
        .task(id: selection) {
            patch = nil
            error = nil
            guard let selection else { return }
            do {
                let result = try await query.patch(for: selection)
                if !Task.isCancelled { patch = result }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }
}
