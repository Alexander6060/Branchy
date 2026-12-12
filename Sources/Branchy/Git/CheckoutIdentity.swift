import Foundation

// File IDs catch replacement clones even when their path, branch and SHA are identical.
struct CheckoutIdentity: Equatable, Sendable, Codable {
    private struct Node: Equatable, Sendable, Codable {
        let file: UInt64
        let volume: Int32
        init(_ path: String) throws {
            var info = stat()
            guard stat(path, &info) == 0 else { throw BranchyError("Folder unavailable at \(path).") }
            file = info.st_ino
            volume = info.st_dev
        }
    }

    let path: String
    let admin: String
    let common: String
    private let rootID, adminID, commonID, markerID: Node
    private let gitPointer: Data?
    private let commonPointer: Data?

    // Linked worktrees use small text pointers. Their contents can change in place
    // without replacing either end of the link or changing the marker inode.
    private static func pointer(_ path: String) throws -> Data? {
        var metadata = stat()
        if lstat(path, &metadata) != 0 {
            if errno == ENOENT { return nil }
            throw BranchyError("Cannot inspect the Git pointer at \(path).")
        }
        if metadata.st_mode & S_IFMT == S_IFDIR { return nil }
        guard metadata.st_mode & S_IFMT == S_IFREG, metadata.st_size > 0, metadata.st_size <= 8192 else {
            throw BranchyError("Unexpected Git pointer at \(path). Reopen the repository to check it.")
        }
        let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? file.close() }
        guard let bytes = try file.read(upToCount: 8193), bytes.count == metadata.st_size else {
            throw BranchyError("Cannot verify the Git pointer at \(path).")
        }
        return bytes
    }

    init(path: String, admin: String, common: String) throws {
        self.path = path
        self.admin = admin
        self.common = common
        rootID = try Node(path)
        adminID = try Node(admin)
        commonID = try Node(common)
        let marker = admin == path ? path : path + "/.git"
        markerID = try Node(marker)
        gitPointer = try Self.pointer(marker)
        commonPointer = try Self.pointer(admin + "/commondir")
    }

    func verify() throws {
        guard try self == Self(path: path, admin: admin, common: common) else {
            throw BranchyError("The repository at \(path) was replaced. Reopen the folder before continuing.")
        }
    }
}

// All entry points, including the history and changes panes, share the same approval snapshot.
final class CheckoutAccess: @unchecked Sendable {
    static let shared = CheckoutAccess()
    private let lock = NSLock()
    private var identities: [String: CheckoutIdentity] = [:]
    private var exclusions: [String] = []

    func sync(_ repos: [Repository], excluding: [String]) {
        let snapshots = repos.flatMap(\.trees).compactMap(\.identity)
        lock.withLock {
            identities = Dictionary(snapshots.map { ($0.path, $0) }, uniquingKeysWith: { first, _ in first })
            exclusions = excluding.map(Discovery.canonical)
        }
    }

    func verify(_ path: String) throws {
        let resolved = Discovery.canonical(path)
        let (identity, blocked) = lock.withLock {
            (identities[resolved] ?? identities[path], Discovery.isExcluded(resolved, from: exclusions))
        }
        guard !blocked else { throw BranchyError("This folder is excluded in Settings.") }
        try identity?.verify()
    }
}
