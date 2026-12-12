import Foundation

/// --literal-pathspecs disables globbing, but an exact directory name still
/// selects its descendants. A file/directory transition can affect other rows
/// even when the working path is missing or its contents are ignored.
struct ChangePathGuard {
    private let paths: [String]
    private let selected: Set<Data>
    private let parents: Set<Data>

    init(files: [WorktreeChange]) throws {
        paths = files.flatMap(\.paths)
        let names = Set(paths.map { Data($0.utf8) })
        var directories = Set<Data>()
        for name in names {
            for separator in name.indices where name[separator] == 47 {
                directories.insert(name[..<separator])
            }
        }
        guard directories.isDisjoint(with: names) else { throw ChangeFailure.overlap }
        selected = names
        parents = directories
    }

    /// Both ls-files and ls-tree use NUL delimiters. Compare raw bytes, including
    /// non-UTF-8 names, so unrelated paths cannot be folded together by String.
    func check(listing: Data) throws {
        for path in listing.split(separator: 0) {
            guard !parents.contains(path) else { throw ChangeFailure.overlap }
            for separator in path.indices where path[separator] == 47 {
                if selected.contains(path[..<separator]) { throw ChangeFailure.overlap }
            }
        }
    }

    func checkWorktree(at root: String) throws {
        for path in paths {
            let parts = path.split(separator: "/", omittingEmptySubsequences: false)
            var component = root
            for (i, part) in parts.enumerated() {
                guard !part.isEmpty, part != ".", part != ".." else { throw ChangeFailure.unsupportedPath }
                component += "/" + part
                var info = stat()
                guard lstat(component, &info) == 0 else {
                    if errno == ENOENT { break }
                    throw ChangeFailure.overlap
                }
                let type = info.st_mode & S_IFMT
                if i == parts.count - 1 {
                    guard type == S_IFREG || type == S_IFLNK else { throw ChangeFailure.overlap }
                } else {
                    guard type == S_IFDIR else { throw ChangeFailure.overlap }
                }
            }
        }
    }
}

extension ChangesSnapshot {
    /// Run while holding the shared write lock. Inspect both trees before the
    /// final status and lstat checks, including old and new paths of renames.
    func verifyFileSelection(_ files: [WorktreeChange]) async throws {
        let guardPaths = try ChangePathGuard(files: files)
        async let index = Command.run("git", ["ls-files", "--cached", "-z"], at: path)
        if let head = changes.head {
            let tree = try await Command.run("git", ["ls-tree", "-r", "-z", "--name-only", head], at: path)
            try guardPaths.check(listing: tree)
        }
        try await guardPaths.check(listing: index)
        try await verify(files: files)
        try guardPaths.checkWorktree(at: path)
    }
}
