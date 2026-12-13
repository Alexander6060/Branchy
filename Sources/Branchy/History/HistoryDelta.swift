import Foundation

struct HistoryFile: Identifiable, Hashable, Sendable {
    let path: String
    let original: String?
    let code: String
    var additions: Int?
    var deletions: Int?

    var id: Data { Data(path.utf8) }
    var displayPath: String { original.map { "\($0) → \(path)" } ?? path }
    var paths: [String] { [original, path].compactMap { $0 } }
    var binary: Bool { additions == nil || deletions == nil }
    var large: Bool { (additions ?? 0) + (deletions ?? 0) > 2500 }

    // --raw and --numstat share the same order. Renames emit two extra NUL fields
    // in numstat. Don't split pathnames on tabs or newlines.
    static func parse(_ raw: String) throws -> [Self] {
        let fields = raw.gitFields("\0", omittingEmpty: true)
        var files = [Self]()
        var cursor = 0
        func next() throws -> Substring {
            guard fields.indices.contains(cursor) else { throw BranchyError("Git returned an incomplete file list.") }
            defer { cursor += 1 }
            return fields[cursor]
        }
        while fields.indices.contains(cursor), fields[cursor].hasPrefix(":") {
            let header = try next().gitFields(" ", omittingEmpty: true)
            guard let code = header.last?.first else { throw BranchyError("Git returned an unknown file status.") }
            let source = "RC".contains(code) ? try String(next()) : nil
            files.append(Self(path: try String(next()), original: source, code: String(code)))
        }
        for index in files.indices {
            let stats = try next().gitFields("\t", maxSplits: 2)
            guard stats.count == 3 else { throw BranchyError("Git returned incomplete file statistics.") }
            files[index].additions = Int(stats[0])
            files[index].deletions = Int(stats[1])
            if stats[2].isEmpty {
                _ = try next()
                _ = try next()
            }
        }
        return files
    }
}

struct HistoryDelta: Hashable, Sendable {
    let base: String?
    let target: String

    enum Style: Sendable { case unified, blame }

    private func diff(_ options: [String]) -> [String] {
        let common = [
            "--literal-pathspecs", "diff-tree", "-r", "-M", "--no-commit-id",
            "--no-ext-diff", "--no-textconv", "--no-color",
        ]
        return common + options + (base.map { [$0, target] } ?? ["--root", target]) + ["--"]
    }

    func files(at path: String) async throws -> [HistoryFile] {
        try await HistoryFile.parse(Git.run(diff(["--raw", "--numstat", "-z"]), at: path))
    }

    func preview(
        _ file: HistoryFile, at path: String, style: Style, ignoreSpaces: Bool,
        full: Bool
    ) async throws -> (text: String, truncated: Bool) {
        guard !file.paths.contains(where: { $0.contains("\u{fffd}") }) else {
            throw BranchyError("Git returned a path that can’t be displayed as UTF-8.")
        }
        let args: [String]
        if style == .blame {
            var blame = ["--literal-pathspecs", "blame", "--abbrev=9", "--date=short"]
            if ignoreSpaces { blame.append("-w") }
            if !full { blame += ["-L", "1,+2501"] }
            args = blame + [target, "--", file.path]
        } else {
            var options = ["--patch"]
            if ignoreSpaces { options.append("--ignore-all-space") }
            args = diff(options) + file.paths
        }
        let limit = 250_000
        let result = try await Git.run(args, at: path, output: full ? .memory : .prefix(limit + 1))
        if !full {
            let bytes = result.utf8.prefix(limit)
            if bytes.endIndex < result.endIndex { return (String(decoding: bytes, as: UTF8.self), true) }
            if style == .blame && result.split(separator: "\n").count >= 2501 { return (result, true) }
        }
        return (result, false)
    }
}
