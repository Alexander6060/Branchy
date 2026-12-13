import Foundation

struct PartialPatch {
    struct Hunk {
        let oldStart: Int
        let newStart: Int
        let oldCount: Int
        let newCount: Int

        init?(_ header: String) {
            guard header.hasPrefix("@@ -") else { return nil }
            let parts = header.split(separator: " ", maxSplits: 4)
            guard parts.count >= 4, parts[3] == "@@", parts[2].hasPrefix("+") else { return nil }
            func span(_ value: Substring) -> (Int, Int)? {
                let range = value.dropFirst().split(separator: ",")
                guard let first = range.first, let start = Int(first), start >= 0,
                    start <= Int(Int32.max)
                else { return nil }
                let count = range.count > 1 ? Int(range[1]) ?? -1 : 1
                guard count >= 0 else { return nil }
                return (start, count)
            }
            guard let old = span(parts[1]), let new = span(parts[2]) else { return nil }
            (oldStart, oldCount) = old
            (newStart, newCount) = new
        }
    }

    let lines: [String]

    init(_ text: String, lineLimit: Int = .max) {
        // Split at the byte level. A CR in a CRLF file is part of the Git patch payload.
        let parts = text.utf8.split(separator: 10, maxSplits: lineLimit, omittingEmptySubsequences: false)
        var content = parts.prefix(lineLimit).map { String(decoding: $0, as: UTF8.self) }
        if parts.count <= lineLimit && content.last == "" { content.removeLast() }
        lines = content
    }

    /// A nil line index includes the whole hunk. For a single line, keep context on the
    /// side being patched (the index) and express all omitted edits relative to that side.
    func data(hunk index: Int, line selected: Int?, reverse: Bool) throws -> Data {
        guard lines.indices.contains(index), let hunk = Hunk(lines[index]),
            lines.filter({ $0.hasPrefix("diff --git ") }).count == 1,
            let first = lines.firstIndex(where: { $0.hasPrefix("@@ ") }), first >= 2,
            lines[first - 2].hasPrefix("--- a/") || lines[first - 2].hasPrefix("--- \"a/")
                || lines[first - 2] == "--- /dev/null",
            lines[first - 1].hasPrefix("+++ b/") || lines[first - 1].hasPrefix("+++ \"b/")
                || lines[first - 1] == "+++ /dev/null"
        else {
            throw ChangeFailure.unsupportedPatch
        }
        var body: [String] = []
        var edited = false
        var includedPrevious = false
        var oldCount = 0
        var newCount = 0
        for offset in (index + 1)..<lines.count {
            let line = lines[offset]
            if line.hasPrefix("@@ ") { break }
            if line.hasPrefix("\\ ") {
                if includedPrevious { body.append(line) }
                continue
            }
            includedPrevious = false
            guard let marker = line.first, "+- ".contains(marker) else { throw ChangeFailure.unsupportedPatch }
            if marker == " " || selected == nil || selected == offset {
                if marker != " " { edited = true }
                if marker != "+" { oldCount += 1 }
                if marker != "-" { newCount += 1 }
                body.append(line)
            } else if marker == (reverse ? "+" : "-") {
                body.append(" " + String(line.dropFirst()))
                oldCount += 1
                newCount += 1
            } else {
                continue
            }
            includedPrevious = true
        }
        guard edited, reverse ? hunk.newCount == newCount : hunk.oldCount == oldCount else {
            throw ChangeFailure.unsupportedPatch
        }
        let base = reverse ? hunk.newStart : hunk.oldStart
        let firstLine = base + ((reverse ? newCount : oldCount) == 0 ? 1 : 0)
        let oldStart = firstLine - (oldCount == 0 ? 1 : 0)
        let newStart = firstLine - (newCount == 0 ? 1 : 0)
        let header = "@@ -\(oldStart),\(oldCount) +\(newStart),\(newCount) @@"
        var oldPath = lines[first - 2]
        var newPath = lines[first - 1]
        var preamble = [lines[0]]
        // If undoing only part of an addition or staging part of a deletion, both
        // sides still have a file. Keep Git's quoting, mode and line endings intact.
        if oldPath == "--- /dev/null", oldCount > 0 {
            oldPath =
                newPath.hasPrefix("+++ \"b/") ? "--- \"a/" + newPath.dropFirst(7) : "--- a/" + newPath.dropFirst(6)
        }
        if newPath == "+++ /dev/null", newCount > 0 {
            newPath =
                oldPath.hasPrefix("--- \"a/") ? "+++ \"b/" + oldPath.dropFirst(7) : "+++ b/" + oldPath.dropFirst(6)
        }
        if oldPath == "--- /dev/null" || newPath == "+++ /dev/null" {
            guard
                let mode = lines.prefix(first).first(where: {
                    $0.hasPrefix("new file mode ") || $0.hasPrefix("deleted file mode ")
                })
            else { throw ChangeFailure.unsupportedPatch }
            preamble.append(mode)
        }
        let patch = preamble + [oldPath, newPath, header] + body
        return Data((patch.joined(separator: "\n") + "\n").utf8)
    }
}
