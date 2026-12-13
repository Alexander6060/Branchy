import Foundation

struct BranchyError: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

enum Command {
    enum Output: Sendable {
        case memory
        case prefix(Int)
        case tail(Int)
        case file(URL)
    }

    // LaunchServices supplies a different PATH from an interactive shell.
    static let directories: [String] = {
        let system = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        return system
            + (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .components(separatedBy: ":").filter { $0.hasPrefix("/") && !system.contains($0) }
    }()

    static func executable(_ name: String) -> String? {
        if name.hasPrefix("/") { return FileManager.default.isExecutableFile(atPath: name) ? name : nil }
        return directories.lazy.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    // /usr/bin/git launches the selected developer tool on every invocation.
    // Resolve that tool once, keeping the normal PATH priority and fallback.
    private static let appleGit: String? = {
        let lookup = ChildProcess(
            binary: "/usr/bin/xcrun", arguments: ["--find", "git"], directory: "/", environment: [:])
        guard let data = try? lookup.execute(input: nil, mode: .memory),
            let path = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .newlines),
            path.hasPrefix("/")
        else { return nil }
        return path
    }()

    static func run(
        _ executable: String, _ arguments: [String], at path: String, input: Data? = nil,
        environment: [String: String] = [:], output: Output = .memory
    ) async throws -> Data {
        try CheckoutAccess.shared.verify(path)
        guard let binary = self.executable(executable) else {
            throw BranchyError("Couldn’t find \(executable). Install it and try again.")
        }
        let tool = binary == "/usr/bin/git" ? appleGit.flatMap(Self.executable) ?? binary : binary
        let job = ChildProcess(binary: tool, arguments: arguments, directory: path, environment: environment)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(with: Result { try job.execute(input: input, mode: output) })
                }
            }
        } onCancel: {
            job.cancel()
        }
    }

    static func redacted(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?i)(https?://)[^\s/]+@"#, with: "$1•••@", options: .regularExpression)
            .replacingOccurrences(
                of: #"(github_pat_|gh[opusr]_)[a-zA-Z0-9_]+"#, with: "•••", options: .regularExpression)
    }
}

private final class ChildProcess: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var cancelled = false

    init(binary: String, arguments: [String], directory: String, environment: [String: String]) {
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = arguments
        process.currentDirectoryURL = URL(fileURLWithPath: directory, isDirectory: true)
        var env = ProcessInfo.processInfo.environment
        for key in [
            "GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
            "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_PREFIX", "GIT_CONFIG_COUNT",
        ] { env[key] = nil }
        env["PATH"] = Command.directories.joined(separator: ":")
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_OPTIONAL_LOCKS"] = "0"
        env["GIT_PAGER"] = "cat"
        env["GIT_EDITOR"] = "/usr/bin/true"
        env["LC_ALL"] = "C"
        process.environment = env.merging(environment) { _, override in override }
    }

    func cancel() {
        lock.withLock {
            cancelled = true
            if process.isRunning { process.terminate() }
        }
    }

    func execute(input: Data?, mode: Command.Output) throws -> Data {
        let pipe = Pipe()
        var download: Download?
        if case .file(let destination) = mode {
            let pending = try Download(destination)
            download = pending
            process.standardOutput = pending.file
        } else {
            process.standardOutput = pipe
        }
        // A private, immediately unlinked file prevents stderr and stdin backpressure deadlocks.
        let errors = try Self.scratch()
        defer { try? errors.close() }
        process.standardError = errors
        let source = try input.map { bytes -> FileHandle in
            let handle = try Self.scratch()
            try handle.write(contentsOf: bytes)
            try handle.seek(toOffset: 0)
            return handle
        }
        defer { try? source?.close() }
        process.standardInput = source ?? FileHandle.nullDevice
        // waitUntilExit can spend another run loop interval waiting after stdout closes.
        let terminated = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in terminated.signal() }
        try lock.withLock {
            if cancelled { throw CancellationError() }
            try process.run()
        }
        // FileHandle can retain every temporary buffer until the dispatch job ends.
        func readChunk() throws -> Data? {
            try autoreleasepool { try pipe.fileHandleForReading.read(upToCount: 65536) }
        }
        var data = Data()
        switch mode {
        case .memory: data = try pipe.fileHandleForReading.readToEnd() ?? Data()
        case .prefix(let limit):
            // Keep draining stdout so Git can exit and report errors even for large diffs.
            while let chunk = try readChunk(), !chunk.isEmpty {
                if data.count < limit { data.append(chunk.prefix(limit - data.count)) }
            }
        case .tail(let limit):
            while let chunk = try readChunk(), !chunk.isEmpty {
                data.append(chunk)
                if data.count > max(0, limit) { data = data.suffix(max(0, limit)) }
            }
        case .file: break
        }
        terminated.wait()
        if lock.withLock({ cancelled }) { throw CancellationError() }
        if process.terminationStatus != 0 {
            try errors.seek(toOffset: 0)
            let error = try errors.read(upToCount: 32768) ?? Data()
            let text = String(decoding: error.isEmpty ? data.prefix(4096) : error, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw BranchyError(
                text.isEmpty ? "Command failed (exit \(process.terminationStatus))." : Command.redacted(text))
        }
        try download?.commit()
        return data
    }

    private static func scratch() throws -> FileHandle {
        var name = FileManager.default.temporaryDirectory.appendingPathComponent("branchy-XXXXXX").path.utf8CString
        return try name.withUnsafeMutableBufferPointer { buffer in
            guard let ptr = buffer.baseAddress else { throw BranchyError("Cannot prepare command I/O.") }
            let fd = mkstemp(ptr)
            guard fd >= 0 else { throw POSIXError(.EIO) }
            unlink(ptr)
            return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        }
    }
}

// Write directly to a sibling of the requested destination. An atomic exclusive
// rename prevents a late Finder copy from being overwritten by a download.
private final class Download {
    let file: FileHandle
    let destination: URL
    private let temporary: URL
    private var committed = false

    init(_ destination: URL) throws {
        self.destination = destination
        temporary = destination.deletingLastPathComponent().appendingPathComponent(".branchy-" + UUID().uuidString)
        let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    func commit() throws {
        try file.synchronize()
        try file.close()
        guard renamex_np(temporary.path, destination.path, UInt32(RENAME_EXCL)) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        committed = true
    }

    deinit { if !committed { try? FileManager.default.removeItem(at: temporary) } }
}
