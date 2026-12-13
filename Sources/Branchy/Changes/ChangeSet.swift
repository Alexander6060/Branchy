import Foundation

enum ChangeFailure: LocalizedError {
    case stale, overlap, unsupportedPath, unsupportedPatch, unsupportedFile, conflictMarkers, incompleteStatus

    var errorDescription: String? {
        switch self {
        case .stale: "This checkout changed. Review the refreshed files and try again. Your commit draft is saved."
        case .overlap:
            "A selected path overlaps a directory or another file. Review this change in Terminal to protect the other files."
        case .unsupportedPath: "This file path can't be handled safely in Branchy. Use Git in Terminal for this file."
        case .unsupportedPatch: "This edit cannot be split safely. Stage or unstage the entire file."
        case .unsupportedFile: "This file requires an external editor. Refresh after saving, then mark it resolved."
        case .conflictMarkers: "The file still contains conflict markers. Resolve them before staging."
        case .incompleteStatus: "Git returned an incomplete status. Refresh to check the worktree again."
        }
    }
}

enum ChangeGroup: String, CaseIterable, Hashable {
    case conflicts = "Conflicts"
    case staged = "Staged"
    case unstaged = "Unstaged"
    case untracked = "Untracked"
}

struct WorktreeChange: Identifiable, Hashable {
    let group: ChangeGroup
    let code: String
    let path: String
    var source: String?
    var blobs: [String] = []
    var submodule = false

    // Git compares path bytes. Swift String equality also accepts canonically equivalent spellings.
    var id: Data { Data((group.rawValue + "\0" + path).utf8) }
    var paths: [String] { code == "R" ? [source, path].compactMap { $0 } : [path] }
    var displayPath: String { source.map { "\($0) → \(path)" } ?? path }
    var status: String {
        if group == .conflicts { return "Conflict (\(code))" }
        if submodule { return "Submodule" }
        switch code {
        case "?": return "Untracked"
        case "A": return "Added"
        case "D": return "Deleted"
        case "R": return "Renamed"
        case "C": return "Copied"
        case "T": return "Type changed"
        default: return "Modified"
        }
    }
}

struct ChangeSet {
    let files: [WorktreeChange]
    private let groups: [ChangeGroup: [WorktreeChange]]
    private var positions = [Data: Int]()
    var head: String?
    var branch = ""

    init(porcelain: String) throws {
        var files = [WorktreeChange]()
        var records = porcelain.gitFields("\0", omittingEmpty: true).makeIterator()
        while let record = records.next() {
            if record.hasPrefix("# branch.oid ") {
                let oid = String(record.dropFirst("# branch.oid ".count))
                head = oid == "(initial)" ? nil : oid
            } else if record.hasPrefix("# branch.head ") {
                let name = String(record.dropFirst("# branch.head ".count))
                branch = name == "(detached)" ? "HEAD" : name
            } else if record.hasPrefix("? ") {
                files.append(WorktreeChange(group: .untracked, code: "?", path: String(record.dropFirst(2))))
            } else if !record.hasPrefix("# ") && !record.hasPrefix("! ") {
                // Record 2 has a second NUL field, even when either name contains whitespace.
                let count: Int
                switch record.first {
                case "1": count = 8
                case "2": count = 9
                case "u": count = 10
                default: throw ChangeFailure.incompleteStatus
                }
                let fields = record.gitFields(" ", maxSplits: count)
                guard fields.count == count + 1, fields[1].count == 2 else { throw ChangeFailure.incompleteStatus }
                let path = String(fields[count])
                let code = fields[1]
                let submodule = fields[2].hasPrefix("S")
                if count == 10 {
                    files.append(
                        WorktreeChange(
                            group: .conflicts, code: String(code), path: path,
                            blobs: fields[7...9].map(String.init), submodule: submodule))
                    continue
                }
                var source: String?
                if count == 9 {
                    guard let original = records.next() else { throw ChangeFailure.incompleteStatus }
                    source = String(original)
                }
                for (group, letter) in [(ChangeGroup.staged, code.prefix(1)), (.unstaged, code.suffix(1))]
                where letter != "." {
                    files.append(
                        WorktreeChange(
                            group: group, code: String(letter), path: path,
                            source: "RC".contains(letter) ? source : nil, submodule: submodule))
                }
            }
        }
        guard !branch.isEmpty else { throw ChangeFailure.incompleteStatus }
        for (index, file) in files.enumerated() {
            positions[file.id] = index
            for path in file.paths {
                guard !path.isEmpty, !path.hasPrefix("/"), !path.contains("\u{fffd}"),
                    !path.split(separator: "/").contains("..")
                else { throw ChangeFailure.unsupportedPath }
            }
        }
        self.files = files
        groups = Dictionary(grouping: files, by: \.group)
    }

    func group(_ group: ChangeGroup) -> [WorktreeChange] { groups[group] ?? [] }

    func file(_ id: Data?) -> WorktreeChange? {
        guard let id, let index = positions[id] else { return nil }
        return files[index]
    }

    func selection(after previous: WorktreeChange?) -> Data? {
        if let previous {
            if positions[previous.id] != nil { return previous.id }
            if let moved = files.first(where: { $0.path.utf8.elementsEqual(previous.path.utf8) }) { return moved.id }
        }
        return ChangeGroup.allCases.lazy.compactMap { group($0).first?.id }.first
    }
}

enum PendingOperation: String, Equatable {
    case merge, rebase
    case cherryPick = "cherry-pick"
    case revert, am
    var title: String {
        switch self {
        case .merge: "Merge"
        case .rebase: "Rebase"
        case .cherryPick: "Cherry-pick"
        case .revert: "Revert"
        case .am: "Apply patches"
        }
    }

    struct State: Equatable {
        let operation: PendingOperation
        let target: String
        var progress = ""
        var amendHead: String?
        var isEditStop = false
        var originalHead = ""
        var onto = ""
        fileprivate var todo: FileStamp?
        var allowsSkip: Bool { operation != .merge && !isEditStop }
        var editingCommit: Bool { amendHead != nil }
    }

    static func read(at gitDirectory: String, head: String? = nil) -> State? {
        let root = URL(fileURLWithPath: gitDirectory, isDirectory: true)
        func exists(_ file: String) -> Bool {
            FileManager.default.fileExists(atPath: root.appendingPathComponent(file).path)
        }
        func value(_ file: String) -> String {
            (try? String(contentsOf: root.appendingPathComponent(file), encoding: .utf8))?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        if exists("rebase-merge") || exists("rebase-apply") {
            let last = value("rebase-merge/done").split(separator: "\n").last?.split(separator: " ") ?? []
            let stopped = value("rebase-merge/stopped-sha")
            let original = value("REBASE_HEAD")
            let amend = value("rebase-merge/amend")
            // A failed edit also leaves stopped-sha and a completed todo line. Only
            // a successful replay records the actual (possibly rewritten) HEAD in amend.
            let editable =
                last.count > 1 && (last[0] == "edit" || last[0] == "e") && stopped == original
                && stopped.hasPrefix(last[1]) && !stopped.isEmpty && !amend.isEmpty && amend == (head ?? value("HEAD"))
            let stateFolder = exists("rebase-merge") ? "rebase-merge" : "rebase-apply"
            return State(
                operation: exists("rebase-apply/applying") ? .am : .rebase,
                target: original, progress: value("rebase-merge/msgnum") + value("rebase-apply/next"),
                amendHead: editable ? amend : nil, isEditStop: !amend.isEmpty,
                originalHead: value(stateFolder + "/orig-head"), onto: value(stateFolder + "/onto"),
                todo: FileStamp(gitDirectory + "/rebase-merge/git-rebase-todo"))
        }
        for (operation, name) in [
            (PendingOperation.merge, "MERGE_HEAD"), (.cherryPick, "CHERRY_PICK_HEAD"), (.revert, "REVERT_HEAD"),
        ] {
            if exists(name) {
                return State(
                    operation: operation, target: value(name), todo: FileStamp(gitDirectory + "/sequencer/todo"))
            }
        }
        let todo = value("sequencer/todo")
        if !todo.isEmpty { return State(operation: todo.hasPrefix("revert ") ? .revert : .cherryPick, target: todo) }
        return nil
    }
}

private struct FileStamp: Equatable {
    let inode: ino_t
    let size: off_t
    let seconds: Int
    let nanoseconds: Int

    init?(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        inode = info.st_ino
        size = info.st_size
        seconds = info.st_ctimespec.tv_sec
        nanoseconds = info.st_ctimespec.tv_nsec
    }
}

struct ChangesSnapshot: Identifiable {
    let id = UUID()
    let path: String
    let changes: ChangeSet
    let pending: PendingOperation.State?
    private let rawStatus: Data
    private let stamps: [Data: FileStamp]

    var operation: PendingOperation? { pending?.operation }
    var editingCommit: Bool {
        guard let head = changes.head else { return false }
        return operation == .rebase && pending?.amendHead == head
    }

    private static func status(at path: String) async throws -> (Data, String) {
        async let directory = Git.line(["rev-parse", "--absolute-git-dir"], at: path)
        let data = try await Command.run(
            "git",
            [
                "status", "--porcelain=v2", "--branch", "--no-ahead-behind",
                "--untracked-files=all", "-z",
            ], at: path)
        return try await (data, directory)
    }

    static func read(at path: String) async throws -> ChangesSnapshot {
        let (data, directory) = try await status(at: path)
        let changes = try ChangeSet(porcelain: String(decoding: data, as: UTF8.self))
        var stamps: [Data: FileStamp] = [:]
        for file in changes.files where file.group != .staged {
            stamps[file.id] = FileStamp(path + "/" + file.path)
        }
        let pending = PendingOperation.read(at: directory, head: changes.head)
        return ChangesSnapshot(
            path: path, changes: changes, pending: pending, rawStatus: data, stamps: stamps)
    }

    func verify(files: [WorktreeChange] = []) async throws {
        // Compare the full status bytes first. Only the requested working files
        // need fresh metadata when their status codes have stayed the same.
        let (data, directory) = try await Self.status(at: path)
        guard data == rawStatus, PendingOperation.read(at: directory, head: changes.head) == pending,
            files.allSatisfy({ $0.group == .staged || stamps[$0.id] == FileStamp(path + "/" + $0.path) })
        else {
            throw ChangeFailure.stale
        }
    }
}
