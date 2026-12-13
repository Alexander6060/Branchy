import XCTest

@testable import Branchy

// Run with BRANCHY_BENCHMARK=1 swift test -c release --filter PerformanceTests
final class PerformanceTests: XCTestCase {
    func testLocalWorkloads() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["BRANCHY_BENCHMARK"] == "1")
        let oid = String(repeating: "a", count: 40)
        let raw = (0..<10_000).map { i in
            let prefix = i % 10 == 0 ? "refs/heads/" : "refs/remotes/origin/"
            return "\(prefix)feature/cache-\(i * 7919 % 10_000)\t\t\t\(oid)\t\t\n"
        }.joined()
        let refs = BranchRef.parse(raw)
        let repo = Repository(id: "/repo", trees: [], refs: refs, remotes: ["origin"])
        try await time("Parse 10k refs") { BranchRef.parse(raw).count }
        try await time("Sort 10k branches") { await BranchSearch(refs).matches(query: "").count }
        let search = await BranchSearch(refs)
        try await time("List 10k branches") { search.matches(query: "").count }
        try await time("Search 10k branches") { search.matches(query: "fc2").count }
        try await time("Resolve 30 remote rows") {
            refs.prefix(34).filter { ref in
                if case .track = repo.checkoutTarget(for: ref) { return true }
                return false
            }.count
        }
        let log = String(repeating: "\(oid)\0\(oid)\0Alex\0alex@example.test\01700000000\0Fix cache\0", count: 4000)
        try await time("Parse 4k commits") { try HistoryCommit.parse(log).count }
        let status = (0..<10_000).map { "1 .M N... 100644 100644 100644 \(oid) \(oid) src/file-\($0).swift\0" }.joined()
        try await time("Count 10k edits") {
            var tree = Checkout(path: "/repo")
            tree.applyStatus(status)
            return tree.changes
        }
        try await time("Read 10k edits") { try ChangeSet(porcelain: "# branch.head main\0" + status).files.count }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.appendingPathComponent("main").path
        _ = try await Git.run(["init", "-b", "main", path], at: root.path)
        _ = try await Git.run(["config", "core.hooksPath", "/dev/null"], at: path)
        let commits = String(
            repeating: "commit refs/heads/main\ncommitter Alex <alex@example.test> 1700000000 +0000\ndata 3\nfix\n\n",
            count: 1000)
        _ = try await Git.run(["fast-import", "--quiet"], at: path, input: Data(commits.utf8))
        try await time("Open 400 commits") { try await HistoryGraph.read(at: path, filter: HistoryFilter()).rows.count }
        for count in [1, 8] {
            for i in 1..<count {
                _ = try await Git.run(["worktree", "add", "--detach", "../tree-\(i)"], at: path)
            }
            let project = try await Repository.load(path: path, exclusions: [])
            try await time("Refresh \(count) worktrees") {
                try await project.reloaded(exclusions: []).trees.filter(\.ready).count
            }
        }
    }

    private func time(_ label: String, work: () async throws -> Int) async throws {
        let expected = try await work()
        XCTAssertGreaterThan(expected, 0)
        var samples = [Double]()
        for _ in 0..<9 {
            let start = ContinuousClock.now
            let result = try await work()
            let elapsed = (ContinuousClock.now - start).components
            samples.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
            XCTAssertEqual(result, expected)
        }
        print("Benchmark \(label) [\(expected)] median \(String(format: "%.3f", samples.sorted()[4])) ms")
    }
}
