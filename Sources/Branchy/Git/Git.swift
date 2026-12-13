import Foundation

enum Git {
    private static let queue = WriteQueue()
    static func run(
        _ args: [String], at path: String, input: Data? = nil,
        environment: [String: String] = [:], output: Command.Output = .memory
    ) async throws -> String {
        let data = try await Command.run("git", args, at: path, input: input, environment: environment, output: output)
        return String(decoding: data, as: UTF8.self)
    }

    static func line(_ args: [String], at path: String) async throws -> String {
        var value = try await run(args, at: path)
        if value.last == "\n" { value.removeLast() }
        return value
    }

    static func commonDirectory(_ path: String) async throws -> String {
        let directory = try await line(["rev-parse", "--path-format=absolute", "--git-common-dir"], at: path)
        return Discovery.canonical(directory)
    }

    // Called inside the repository write lock before moving or losing the last pointer to a commit.
    static func saveRecovery(_ commit: String, at path: String) async throws {
        let ref = "refs/branchy/recovery/\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString)"
        _ = try await run(["update-ref", ref, commit, ""], at: path)
    }

    static func currentBranch(_ path: String) async throws -> String {
        do {
            let full = try await line(["symbolic-ref", "--quiet", "HEAD"], at: path)
            return String(full.dropFirst("refs/heads/".count))
        } catch {
            _ = try await line(["rev-parse", "--verify", "HEAD"], at: path)
            return "HEAD"
        }
    }

    @discardableResult
    static func write(
        _ args: [String], at path: String, expectedBranch: String? = nil,
        expectedHead: String? = nil, input: Data? = nil, environment: [String: String] = [:]
    ) async throws -> String {
        try await withWriteLock(at: path, expectedBranch: expectedBranch) {
            if let expectedHead, try await line(["rev-parse", "HEAD"], at: path) != expectedHead {
                throw BranchyError("The commit changed. Refresh and review the new HEAD.")
            }
            return try await run(args, at: path, input: input, environment: environment)
        }
    }

    static func withWriteLock(
        at path: String, expectedBranch: String?,
        _ operation: @escaping @Sendable () async throws -> String
    ) async throws -> String {
        try await GitActivity.shared.writing {
            let key = try await commonDirectory(path)
            return try await queue.perform(key) {
                try Task.checkCancellation()
                guard try await commonDirectory(path) == key else {
                    throw BranchyError("This repository has moved. Refresh before continuing.")
                }
                if let expectedBranch, try await currentBranch(path) != expectedBranch {
                    throw BranchyError("The checked-out branch changed. Refresh before continuing.")
                }
                return try await operation()
            }
        }
    }
}

private actor WriteQueue {
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    func perform(_ key: String, operation: @Sendable () async throws -> String) async throws -> String {
        if waiting[key] == nil {
            waiting[key] = []
        } else {
            await withCheckedContinuation { waiting[key, default: []].append($0) }
        }
        defer {
            if waiting[key]?.isEmpty == false { waiting[key]?.removeFirst().resume() } else { waiting[key] = nil }
        }
        return try await operation()
    }
}

// Git delimits fields with ASCII bytes. Split without walking Unicode grapheme
// clusters and keep slices of the original buffer until a field is needed.
extension StringProtocol where UTF8View.SubSequence == Substring.UTF8View {
    func gitFields(_ separator: Unicode.Scalar, maxSplits: Int = .max, omittingEmpty: Bool = false) -> [Substring] {
        utf8.split(separator: UInt8(ascii: separator), maxSplits: maxSplits, omittingEmptySubsequences: omittingEmpty)
            .map { Substring($0) }
    }
}
