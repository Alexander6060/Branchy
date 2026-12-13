import SwiftUI

struct PatchRows {
    struct Line: Equatable {
        let index: Int
        let hunk: Int
        let oldNumber: Int?
        let newNumber: Int?
        let value: String
        var comparison: String?

        var changed: Bool { oldNumber == nil || newNumber == nil }
        var addition: Bool { oldNumber == nil }
        var color: Color { addition ? .branchyAccent : .branchyDanger }
    }

    struct Row: Identifiable {
        let id: Int
        var heading: String?
        var hunk = false
        var left: Line?
        var right: Line?
    }

    var rows: [Row] = []
    var additions = 0
    var deletions = 0
    var truncated = false

    init() {}

    init(text: String, split: Bool, expanded: Bool) {
        let overLimit = !expanded && text.utf8.count > 1_048_576
        let visible = overLimit ? String(decoding: text.utf8.prefix(1_048_576), as: UTF8.self) : text
        let previewLines = 1_500
        let all = PartialPatch(visible, lineLimit: expanded ? .max : previewLines + 1).lines
        let limit = expanded ? all.count : min(previewLines, all.count)
        truncated = overLimit || limit != all.count
        var hunk: Int?
        var old = 0
        var new = 0
        var removed: [Line] = []
        var added: [Line] = []
        func flush() {
            guard !removed.isEmpty || !added.isEmpty else { return }
            for i in 0..<min(removed.count, added.count) {
                removed[i].comparison = added[i].value
                added[i].comparison = removed[i].value
            }
            if split {
                for i in 0..<max(removed.count, added.count) {
                    let left = removed.indices.contains(i) ? removed[i] : nil
                    let right = added.indices.contains(i) ? added[i] : nil
                    rows.append(Row(id: left?.index ?? added[i].index, left: left, right: right))
                }
            } else {
                rows += (removed + added).map { Row(id: $0.index, left: $0) }
            }
            added.removeAll(keepingCapacity: true)
            removed.removeAll(keepingCapacity: true)
        }

        for i in 0..<limit {
            let line = all[i]
            if let header = PartialPatch.Hunk(line) {
                flush()
                old = header.oldStart
                new = header.newStart
                hunk = i
                rows.append(Row(id: i, heading: line, hunk: true))
            } else if let index = hunk, line.hasPrefix("-") || line.hasPrefix("+") {
                if line.hasPrefix("-") {
                    if !added.isEmpty { flush() }
                    removed.append(
                        Line(index: i, hunk: index, oldNumber: old, newNumber: nil, value: String(line.dropFirst())))
                    old += 1
                    deletions += 1
                } else {
                    added.append(
                        Line(index: i, hunk: index, oldNumber: nil, newNumber: new, value: String(line.dropFirst())))
                    new += 1
                    additions += 1
                }
            } else if let index = hunk, line.hasPrefix(" ") {
                flush()
                let value = Line(index: i, hunk: index, oldNumber: old, newNumber: new, value: String(line.dropFirst()))
                rows.append(Row(id: i, left: value, right: split ? value : nil))
                old += 1
                new += 1
            } else {
                flush()
                if !line.hasPrefix("\\ ") { hunk = nil }
                if line.hasPrefix("index ") || line.hasPrefix("--- ") || line.hasPrefix("+++ ") { continue }
                rows.append(Row(id: i, heading: line))
            }
        }
        flush()
    }

    static func parse(text: String, split: Bool, expanded: Bool) async -> Self {
        Self(text: text, split: split, expanded: expanded)
    }
}

struct PatchView: View {
    let text: String
    var omitFileTitle = false
    var actionName: String? = nil
    var applyingDisabled = false
    var apply: ((Int, Int?) -> Void)? = nil

    @AppStorage("diff.split") private var split = false
    @AppStorage("diff.whitespace") private var whitespace = false
    @AppStorage("diff.words") private var words = true
    @State private var patch = PatchRows()
    @State private var expanded = false
    @State private var loaded: Request?

    private struct Request: Equatable {
        let text: String
        let split: Bool
        let expanded: Bool
    }
    private var request: Request { Request(text: text, split: split, expanded: expanded) }
    private var canApply: Bool { apply != nil && actionName != nil && !patch.truncated }

    var body: some View {
        VStack(spacing: 0) {
            controls
            Divider()
            if loaded != request {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if patch.rows.isEmpty {
                BranchyEmpty("No text changes", systemImage: "doc.plaintext")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(patch.rows) { row in
                            if let title = row.heading {
                                if !(omitFileTitle && row.id == 0 && title.hasPrefix("diff --git ")) {
                                    heading(title, row: row)
                                }
                            } else if split {
                                HStack(alignment: .top, spacing: 0) {
                                    cell(row.left, right: false)
                                    Divider()
                                    cell(row.right, right: true)
                                }
                            } else {
                                cell(row.left, right: false)
                            }
                        }
                        if patch.truncated {
                            Button("Load full diff") { expanded = true }
                                .frame(maxWidth: .infinity).padding()
                        }
                    }
                    .padding(.bottom, 12)
                }
                .background(Color.branchyCanvas)
            }
        }
        .task(id: request) {
            let active = request
            let next = await PatchRows.parse(text: active.text, split: active.split, expanded: active.expanded)
            guard !Task.isCancelled else { return }
            patch = next
            loaded = active
        }
        .onChange(of: text) { expanded = false }
    }

    private var controls: some View {
        HStack(spacing: 5) {
            if loaded == request {
                HStack(spacing: 6) {
                    Text("+\(patch.additions)").foregroundStyle(Color.branchyAccent)
                    Text("−\(patch.deletions)").foregroundStyle(Color.branchyDanger)
                    if patch.truncated {
                        Button("Load full diff") { expanded = true }.buttonStyle(BranchyButton(.plain))
                    }
                }
                .font(.system(.caption, design: .monospaced, weight: .medium))
                .lineLimit(1)
            }
            Spacer(minLength: 0)
            option("Unified", icon: "rectangle.split.1x2", selected: !split) { split = false }
            option("Side by side", icon: "rectangle.split.2x1", selected: split) { split = true }
            Divider().frame(height: 16).padding(.horizontal, 2)
            option("Highlight word changes", icon: "highlighter", selected: words) { words.toggle() }
            option("Show whitespace", icon: "paragraphsign", selected: whitespace) { whitespace.toggle() }
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(BranchyButton(.plain)).accessibilityLabel("Copy patch").help("Copy patch")
        }
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 34)
    }

    private func option(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .foregroundStyle(selected ? Color.branchyAccent : .branchyDetail)
                .frame(width: 25, height: 25).contentShape(Rectangle())
        }.buttonStyle(.plain).modifier(HoverRow(selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : []).accessibilityLabel(title).help(title)
    }

    private func heading(_ title: String, row: PatchRows.Row) -> some View {
        HStack {
            Text(verbatim: title)
                .font(.system(size: 11, weight: row.hunk ? .regular : .medium, design: .monospaced))
                .foregroundStyle(row.hunk ? Color.branchyDetail : Color.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            if row.hunk, canApply, let name = actionName {
                Button("\(name) hunk") { apply?(row.id, nil) }
                    .buttonStyle(BranchyButton()).controlSize(.small).disabled(applyingDisabled)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, row.hunk ? 6 : 5)
        .background(row.hunk ? Color.branchyAccent.opacity(0.075) : Color.secondary.opacity(0.07))
    }

    private func cell(_ line: PatchRows.Line?, right: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let line {
                if !split || !right { number(line.oldNumber) }
                if !split || right { number(line.newNumber) }
                marker(line)
                PatchLineText(line: line, words: words, whitespace: whitespace)
                    .equatable()
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Spacer(minLength: 0)
            }
        }
        .font(.system(size: 12, design: .monospaced))
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .padding(.trailing, 6)
        .background(line?.changed == true ? line?.color.opacity(0.10) : Color.clear)
    }

    private func number(_ number: Int?) -> some View {
        Text(number.map(String.init) ?? "")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Color.branchyDetail)
            .frame(width: 39, alignment: .trailing)
            .lineLimit(1).minimumScaleFactor(0.7)
            .accessibilityHidden(true)
    }

    @ViewBuilder private func marker(_ line: PatchRows.Line) -> some View {
        if line.changed {
            let symbol = line.addition ? "plus" : "minus"
            if canApply, let actionName {
                Button {
                    apply?(line.hunk, line.index)
                } label: {
                    Image(systemName: symbol + ".circle").foregroundStyle(line.color).frame(width: 19)
                }
                .buttonStyle(.plain).disabled(applyingDisabled)
                .help("\(actionName) this line")
                .accessibilityLabel("\(actionName) line \(line.newNumber ?? line.oldNumber ?? 0)")
            } else {
                Image(systemName: symbol).font(.caption).foregroundStyle(line.color).frame(width: 19)
            }
        } else {
            Color.clear.frame(width: 19, height: 1)
        }
    }
}

// Refreshing the index can change staging controls without changing any line text.
private struct PatchLineText: View, Equatable {
    let line: PatchRows.Line
    let words: Bool
    let whitespace: Bool

    var body: Text {
        func display(_ value: String) -> String {
            guard whitespace else { return value }
            return value.replacingOccurrences(of: " ", with: "·")
                .replacingOccurrences(of: "\t", with: "⇥   ")
                .replacingOccurrences(of: "\r", with: "␍")
        }
        guard words, let other = line.comparison, line.value.utf8.count < 512, other.utf8.count < 512 else {
            return Text(verbatim: display(line.value))
        }
        let tokens = Self.tokens(line.value)
        let changes = tokens.difference(from: Self.tokens(other)).insertions
        let inserted = Set(
            changes.compactMap { change -> Int? in
                if case .insert(let offset, _, _) = change { return offset }
                return nil
            })
        var result = AttributedString()
        for (index, token) in tokens.enumerated() {
            var fragment = AttributedString(display(token))
            if inserted.contains(index) { fragment.backgroundColor = line.color.opacity(0.22) }
            result.append(fragment)
        }
        return Text(result)
    }

    private static func tokens(_ value: String) -> [String] {
        var tokens: [String] = []
        var word = ""
        for character in value {
            if character.isNumber || character.isLetter || character == "_" {
                word.append(character)
            } else {
                if !word.isEmpty {
                    tokens.append(word)
                    word = ""
                }
                tokens.append(String(character))
            }
        }
        if !word.isEmpty { tokens.append(word) }
        return tokens
    }
}
