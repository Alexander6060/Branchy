import Foundation

extension Git {
    enum MergeDiff: String {
        case separate
        case firstParent = "first-parent"
    }

    // A merge can introduce new files that occur in neither parent.
    static func pathsInHistory(_ range: String, mergeDiff: MergeDiff = .separate) -> [String] {
        [
            "log", "--root", "--no-show-signature", "--no-notes", "--diff-merges=" + mergeDiff.rawValue, "--name-only",
            "--no-renames", "--format=", "-z", range, "--",
        ]
    }

    // Status omits assume-unchanged and skip-worktree entries. A sparse
    // checkout may legitimately have missing files, but never discard a
    // present file whose contents Git didn't check.
    static func protectSkippedFiles(at path: String) async throws {
        let entries = try await run(["ls-files", "--cached", "-v", "-z"], at: path)
        for entry in entries.split(separator: "\0") {
            guard let flag = entry.first, flag == "S" || flag.isLowercase else { continue }
            let file = String(decoding: entry.utf8.dropFirst(2), as: UTF8.self)
            var info = stat()
            guard !file.contains("\u{fffd}"), lstat(path + "/" + file, &info) != 0, errno == ENOENT else {
                throw BranchyError(
                    "Git skips checks for \(file). Review the file and clear its assume-unchanged or skip-worktree flag before continuing."
                )
            }
        }
    }

    /// Pass Git arguments that emit affected paths with --name-only --no-renames -z.
    /// Protect both directions of a file/directory conflict on case-insensitive volumes.
    static func protectIgnored(at path: String, changes: [String]) async throws {
        let ignored = try await run(
            [
                "ls-files", "--others", "--ignored", "--exclude-standard", "--directory",
                "--no-empty-directory", "-z",
            ], at: path)
        guard !ignored.isEmpty else { return }
        let changed = try await run(changes, at: path)
        if ignored.contains("\u{fffd}") || changed.contains("\u{fffd}") {
            throw BranchyError("Can’t verify an ignored path. Check the affected files in Terminal before continuing.")
        }
        let protected = ignored.lowercased().split(separator: "\0").map {
            $0.hasSuffix("/") ? String($0.dropLast()) : String($0)
        }
        for file in changed.split(separator: "\0") {
            let normalized = file.lowercased()
            if protected.contains(where: {
                normalized == $0 || normalized.hasPrefix($0 + "/") || $0.hasPrefix(normalized + "/")
            }) {
                throw BranchyError("An ignored file overlaps \(file). Move it to safety before continuing.")
            }
        }
    }
}
