import Darwin
import Foundation
import System

enum Discovery {
    struct Progress: Sendable {
        var count = 0
        var folder = ""
        var found: [String] = []
        var commonDirectories: [String: String] = [:]
        var skipped: [String] = []
    }

    static var localDisks: [String] {
        Mounts().localDisks
    }

    static func canonical(_ path: String) -> String {
        // Git uses physical paths, whereas Foundation drops /private from /var on macOS.
        // Resolve the existing parent even when checking a proposed worktree.
        var current = URL(fileURLWithPath: path).standardizedFileURL
        var suffix = [String]()
        while current.path != "/" {
            if let result = realpath(current.path, nil) {
                defer { free(result) }
                return ([String(cString: result)] + suffix.reversed()).joined(separator: "/")
            }
            suffix.append(current.lastPathComponent)
            current.deleteLastPathComponent()
        }
        return "/" + suffix.reversed().joined(separator: "/")
    }

    static func isExcluded(_ path: String, from exclusions: [String]) -> Bool {
        exclusions.contains { $0 == "/" || path == $0 || path.hasPrefix($0 + "/") }
    }

    // Read only bounded metadata. Never invoke Git, hooks or config includes.
    static func scan(
        roots: [String], excluding: [String], thorough: Bool = false,
        report: @escaping @Sendable (Progress) -> Void
    ) async -> Progress {
        let worker = Task.detached(priority: .utility) {
            var walk = Walk(roots: roots, exclusions: excluding, thorough: thorough)
            return walk.run(report: report)
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}

extension Discovery {
    // Match exclusions conservatively before opening a path. Probing a volume
    // for its case sensitivity or resolving an excluded path can wake a share.
    private static func scanKey(_ path: String) -> String {
        path.folding(options: .caseInsensitive, locale: nil)
    }

    // Expand the startup disk aliases before resolving ".." in relative Git
    // pointers. No other symlinks should be followed during discovery.
    private static func physicalPath(_ path: String, relativeTo parent: String = "/") -> String {
        let absolute = path.hasPrefix("/") ? FilePath(path) : FilePath(parent).appending(path)
        if let first = absolute.components.first, ["tmp", "var", "etc"].contains(scanKey(first.string)) {
            return FilePath("/private" + absolute.string).lexicallyNormalized().string
        }
        return absolute.lexicallyNormalized().string
    }

    // Use cached mount flags both for the picker and to prune nested mounts.
    // Requesting URL resource values from each volume can wake a network share.
    private struct Mounts {
        var localDisks = ["/"]
        var excluded = [String]()

        init() {
            var volumes: UnsafeMutablePointer<statfs>?
            let count = getmntinfo_r_np(&volumes, MNT_NOWAIT)
            guard let volumes else { return }
            defer { free(volumes) }
            let mask = UInt32(MNT_LOCAL | MNT_AUTOMOUNTED | MNT_DONTBROWSE)
            for index in 0..<Int(count) {
                let path = withUnsafeBytes(of: &volumes[index].f_mntonname) {
                    String(bytes: $0.prefix { $0 != 0 }, encoding: .utf8)
                }
                guard let path, path != "/" else { continue }
                if volumes[index].f_flags & mask != UInt32(MNT_LOCAL) {
                    excluded.append(path)
                } else if path.hasPrefix("/Volumes/") {
                    localDisks.append(path)
                }
            }
        }
    }

    private struct Walk {
        private static let noise: Set<String> = [
            "node_modules", ".build", ".swiftpm", "DerivedData", "Pods", "build", "dist", "target",
            ".gradle", ".cache", ".m2", ".npm", ".pnpm-store", ".yarn", ".venv", "venv", "__pycache__",
            ".next", ".turbo", ".nuxt", ".Trash", ".Trashes", ".Spotlight-V100", ".fseventsd",
            ".DocumentRevisions-V100", ".TemporaryItems", "Backups.backupdb",
        ]
        private static let likely: Set<String> = [
            "Desktop", "Documents", "Developer", "Development", "Projects", "Repos", "Repositories",
            "Code", "GitHub", "Workspace", "Work", "Dev", "dev", "src", "code", "repos", "projects",
        ]

        let roots: [String]
        let blocked: Set<String>
        let thorough: Bool
        let metadata: Metadata
        var progress = Progress()
        var nextReport = ContinuousClock.now
        var reportedFirstResult = false

        init(roots: [String], exclusions: [String], thorough: Bool) {
            self.thorough = thorough
            let unsafe = ["/dev", "/System", "/Network", "/net", "/home", "/private/var/vm"]
            let excluded = (exclusions + unsafe + Mounts().excluded).map { scanKey(physicalPath($0)) }
            metadata = Metadata(excluded: excluded)
            let home = physicalPath(NSHomeDirectory())
            var selected = roots.filter { $0.hasPrefix("/") }.map { physicalPath($0) }
            // Enter the user's home before walking unrelated top-level folders or other volumes.
            if selected.contains("/"), home.hasPrefix("/Users/") { selected.insert(home, at: 0) }
            var seen = Set<String>()
            self.roots = selected.filter {
                let key = scanKey($0)
                return seen.insert($0).inserted && !isExcluded(key, from: excluded)
                    && !key.split(separator: "/").contains(".git")
            }
            var skip = Set(excluded + selected + ["/Volumes"])
            if !thorough {
                skip.formUnion([
                    "/Applications", "/Library", "/private", "/usr", "/opt/homebrew/Cellar", home + "/Library",
                ])
            }
            blocked = Set(skip.map(scanKey))
        }

        mutating func run(report: (Progress) -> Void) -> Progress {
            // This walk is synchronous on one worker. Inhibit File Provider downloads
            // for the entire walk, including reads of the Git marker files.
            let type = IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES
            let previous = getiopolicy_np(type, IOPOL_SCOPE_THREAD)
            if previous >= 0 { setiopolicy_np(type, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF) }
            defer { if previous >= 0 { setiopolicy_np(type, IOPOL_SCOPE_THREAD, previous) } }

            // Breadth first: find sibling repositories before walking their source trees.
            for root in roots {
                var level = [root]
                while !level.isEmpty && !Task.isCancelled {
                    var preferred = [String]()
                    var others = [String]()
                    for path in level {
                        if Task.isCancelled { break }
                        inspect(path, preferred: &preferred, others: &others)
                        let first = !reportedFirstResult && !progress.found.isEmpty
                        if first || ContinuousClock.now >= nextReport {
                            progress.folder = path
                            report(progress)
                            reportedFirstResult = !progress.found.isEmpty
                            nextReport = .now + .milliseconds(100)
                        }
                    }
                    level = preferred.isEmpty ? others : preferred + others
                }
            }
            progress.folder = ""
            return progress
        }

        private mutating func inspect(_ path: String, preferred: inout [String], others: inout [String]) {
            progress.count += 1
            guard let fd = metadata.directory(path) else {
                progress.skipped.append(path)
                return
            }
            guard let directory = fdopendir(fd) else {
                close(fd)
                progress.skipped.append(path)
                return
            }
            defer { closedir(directory) }

            let prefix = path == "/" ? "/" : path + "/"
            let start = (preferred.count, others.count)
            var marker = false
            var head = false
            while !Task.isCancelled {
                errno = 0
                guard let entry = readdir(directory) else {
                    if errno != 0 { progress.skipped.append(path) }
                    break
                }
                let type = Int32(entry.pointee.d_type)
                // d_type saves a stat and URL allocation for nearly every ordinary file.
                if type != DT_DIR && type != DT_UNKNOWN && !(type == DT_REG && entry.pointee.d_namlen == 4) {
                    continue
                }
                let length = Int(entry.pointee.d_namlen)
                let name = withUnsafeBytes(of: &entry.pointee.d_name) {
                    String(bytes: $0.prefix(length), encoding: .utf8)
                }
                guard let name, name != ".", name != ".." else { continue }
                if length == 4 && scanKey(name) == ".git" {
                    marker = true
                    continue
                }
                if name == "HEAD" { head = true }
                if type == DT_REG { continue }
                if !thorough
                    && (Self.noise.contains(name) || name.hasSuffix(".app") || name.hasSuffix(".photoslibrary"))
                {
                    continue
                }
                let child = prefix + name
                if blocked.contains(scanKey(child)) { continue }
                if type == DT_UNKNOWN {
                    var info = stat()
                    guard lstat(child, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else { continue }
                }
                if Self.likely.contains(name) { preferred.append(child) } else { others.append(child) }
            }
            guard !Task.isCancelled else { return }
            if marker, let common = metadata.commonDirectory(prefix + ".git", in: path) {
                progress.commonDirectories[path] = common
            } else if head && metadata.isStore(path) {
                // A separate git directory is a store too, but not an extra checkout.
                preferred.removeSubrange(start.0...)
                others.removeSubrange(start.1...)
                guard metadata.isBare(path) else { return }
                progress.commonDirectories[path] = path
            } else {
                return
            }
            progress.found.append(path)
        }
    }

    private struct Metadata {
        let excluded: [String]

        // O_NOFOLLOW_ANY rejects symlinks anywhere in the path, including an
        // intermediate component of a gitdir: pointer outside the selected root.
        func directory(_ path: String) -> Int32? {
            let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC | O_NONBLOCK)
            guard fd >= 0 else { return nil }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_flags & UInt32(SF_DATALESS) == 0 else {
                close(fd)
                return nil
            }
            return fd
        }

        private func isDirectory(_ path: String) -> Bool {
            guard !isExcluded(scanKey(path), from: excluded), let fd = directory(path) else { return false }
            close(fd)
            return true
        }

        private func text(_ path: String, prefixOnly: Bool = false) -> String? {
            guard !isExcluded(scanKey(path), from: excluded) else { return nil }
            let fd = open(path, O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
            guard fd >= 0 else { return nil }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                info.st_flags & UInt32(SF_DATALESS) == 0, info.st_size > 0,
                prefixOnly || info.st_size <= 8192
            else { return nil }
            var bytes = [UInt8](repeating: 0, count: min(8192, Int(info.st_size)))
            guard read(fd, &bytes, bytes.count) == bytes.count, !bytes.contains(0) else { return nil }
            return String(bytes: bytes, encoding: .utf8)?.trimmingCharacters(in: .newlines)
        }

        private func validHead(_ path: String) -> Bool {
            guard let value = text(path + "/HEAD") else { return false }
            if value.hasPrefix("ref: refs/") {
                return value.count > "ref: refs/".count && !value.hasSuffix("/")
                    && !value.dropFirst(5).contains(where: \.isWhitespace)
            }
            return [40, 64].contains(value.utf8.count) && value.allSatisfy { $0.isASCII && $0.isHexDigit }
        }

        private func storage(_ path: String) -> Bool {
            isDirectory(path + "/objects") && isDirectory(path + "/refs")
        }

        func commonDirectory(_ marker: String, in path: String) -> String? {
            if isDirectory(marker) { return isStore(marker) ? marker : nil }
            guard let pointer = text(marker), pointer.hasPrefix("gitdir: "), pointer.count > 8 else { return nil }
            let admin = physicalPath(String(pointer.dropFirst(8)), relativeTo: path)
            guard validHead(admin) else { return nil }
            if let common = text(admin + "/commondir") {
                guard !common.isEmpty, let backlink = text(admin + "/gitdir"),
                    physicalPath(backlink, relativeTo: admin) == marker
                else { return nil }
                let directory = physicalPath(common, relativeTo: admin)
                return storage(directory) ? directory : nil
            }
            return storage(admin) ? admin : nil
        }

        func isStore(_ path: String) -> Bool {
            validHead(path) && storage(path)
        }

        func isBare(_ path: String) -> Bool {
            guard let config = text(path + "/config", prefixOnly: true) else { return false }
            var inCore = false
            for row in config.lowercased().split(whereSeparator: \.isNewline) {
                let line = row.prefix { $0 != "#" && $0 != ";" }.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("[") {
                    inCore = line == "[core]"
                    continue
                }
                guard inCore else { continue }
                let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                guard pair.first?.trimmingCharacters(in: .whitespaces) == "bare" else { continue }
                return pair.count == 1
                    || ["true", "1", "yes", "on"].contains(pair[1].trimmingCharacters(in: .whitespaces))
            }
            return false
        }
    }
}
