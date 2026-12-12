import XCTest

@testable import Branchy

final class DiscoveryTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root { try FileManager.default.removeItem(at: root) }
    }

    private func folder(_ relative: String) throws {
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(relative), withIntermediateDirectories: true)
    }

    private func write(_ relative: String, _ text: String) throws {
        try text.write(to: root.appendingPathComponent(relative), atomically: true, encoding: .utf8)
    }

    private func git(_ arguments: String...) async throws {
        _ = try await Git.run(
            ["-c", "core.hooksPath=/dev/null", "-c", "user.name=Branchy", "-c", "user.email=test@example.invalid"]
                + arguments, at: root.path,
            environment: ["GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_ALLOW_PROTOCOL": "file"])
    }

    private func paths(_ relative: String...) -> Set<String> {
        Set(relative.map { Discovery.canonical(root.appendingPathComponent($0).path) })
    }

    func testNestedLinkedSubmoduleAndBareRepositories() async throws {
        try await git("init", "-b", "main", "Projects/one")
        try await git("-C", "Projects/one", "commit", "--allow-empty", "-m", "Initial")
        try await git("-C", "Projects/one", "worktree", "add", "--detach", "../../Review copy")
        try await git("init", "-b", "main", "Projects/one/.nested")
        try await git("init", "-b", "main", "component")
        try await git("-C", "component", "commit", "--allow-empty", "-m", "Initial")
        try await git(
            "-C", "Projects/one", "submodule", "add", root.appendingPathComponent("component").path, "plugins/child")
        try await git("init", "--bare", "archive")
        try await git("init", "--separate-git-dir=private-store", "separate")
        let result = await Discovery.scan(roots: [root.path], excluding: []) { _ in }
        XCTAssertEqual(
            Set(result.found),
            paths(
                "Projects/one", "Projects/one/.nested", "Projects/one/plugins/child",
                "Review copy", "component", "archive", "separate"))
        let base = Discovery.canonical(root.path)
        XCTAssertEqual(Set(result.commonDirectories.keys), Set(result.found))
        XCTAssertEqual(result.commonDirectories[base + "/Review copy"], base + "/Projects/one/.git")
        XCTAssertEqual(result.commonDirectories[base + "/Projects/one"], base + "/Projects/one/.git")
        XCTAssertEqual(
            result.commonDirectories[base + "/Projects/one/plugins/child"],
            base + "/Projects/one/.git/modules/plugins/child")
        XCTAssertEqual(result.commonDirectories[base + "/archive"], base + "/archive")
        XCTAssertEqual(result.commonDirectories[base + "/separate"], base + "/private-store")
        XCTAssertTrue(result.skipped.isEmpty)
    }

    func testLookalikesAndStalePointersAreRejectedWithoutHidingNestedProjects() async throws {
        try folder("empty/.git")
        try folder("html/.git/objects")
        try folder("html/.git/refs")
        try write("html/.git/HEAD", "Not a Git reference")
        try folder("broken")
        try write("broken/.git", "gitdir: ../missing folder\n")
        try folder("bad marker")
        try write("bad marker/.git", "hello\n")
        try folder("archive/objects")
        try folder("archive/refs")
        try write("archive/HEAD", "header")
        try await git("init", "archive/child")
        try await git("init", "empty/child")
        try await git("init", "-b", "main", "valid")
        try await git("-C", "valid", "commit", "--allow-empty", "-m", "Initial")
        try await git("-C", "valid", "worktree", "add", "--detach", "../linked")
        try folder("stale")
        try FileManager.default.copyItem(
            at: root.appendingPathComponent("linked/.git"),
            to: root.appendingPathComponent("stale/.git"))
        let result = await Discovery.scan(roots: [root.path], excluding: [], thorough: true) { _ in }
        XCTAssertEqual(Set(result.found), paths("archive/child", "empty/child", "valid", "linked"))
    }

    func testExclusionsCoverMetadataAndOverlappingRoots() async throws {
        try await git("init", "discard")
        try await git("init", "discarded")
        try await git("init", "hidden")
        try await git("init", "--separate-git-dir=storage", "external")
        let roots = [root.path, root.path, root.path + "/discarded", root.path + "/discard"]
        let excluded = [root.path + "/discard", root.path + "/hidden/.git", root.path + "/storage"]
        let result = await Discovery.scan(roots: roots, excluding: excluded) { _ in }
        XCTAssertEqual(result.found, [Discovery.canonical(root.path + "/discarded")])
    }

    func testCaseAliasesCannotBypassExclusionsInRootsOrGitPointers() async throws {
        try await git("init", "Private/Project")
        let alias = root.path + "/private"
        guard FileManager.default.fileExists(atPath: alias) else {
            throw XCTSkip("This volume distinguishes case variants.")
        }
        try await git("init", "PrivateSibling")
        try folder("Scan/External")
        try write("Scan/External/.git", "gitdir: ../../private/Project/.git\n")
        try folder("Scan/Linked")
        try write("Scan/Linked/.git", "gitdir: ../../admin\n")
        try folder("admin")
        try write("admin/HEAD", "ref: refs/heads/topic\n")
        try write("admin/gitdir", "../Scan/Linked/.git\n")
        try write("admin/commondir", "../PRIVATE/Project/.git\n")

        let baseline = await Discovery.scan(roots: [root.path + "/Scan"], excluding: []) { _ in }
        XCTAssertEqual(Set(baseline.found), paths("Scan/External", "Scan/Linked"))
        let excluded = [root.path + "/Private"]
        let direct = await Discovery.scan(roots: [alias + "/Project"], excluding: excluded) { _ in }
        XCTAssertEqual(direct.count, 0)
        let parent = await Discovery.scan(roots: [root.path], excluding: [alias]) { _ in }
        XCTAssertEqual(parent.found, [Discovery.canonical(root.path + "/PrivateSibling")])
    }

    func testNoTraversalThroughLinksOrGitStores() async throws {
        try await git("init", "outside")
        try await git("init", "scan/project")
        try await git("init", "scan/project/.git/objects/fake")
        try folder("scan/marker")
        try folder("scan/pointer")
        try FileManager.default.createSymbolicLink(atPath: root.path + "/scan/alias", withDestinationPath: "../outside")
        try FileManager.default.createSymbolicLink(atPath: root.path + "/scan/loop", withDestinationPath: ".")
        try FileManager.default.createSymbolicLink(
            atPath: root.path + "/scan/marker/.git", withDestinationPath: "../../outside/.git")
        try write("scan/pointer/.git", "gitdir: ../alias/.git\n")
        let roots = [root.path + "/scan", root.path + "/scan/alias", root.path + "/scan/project/.git"]
        let result = await Discovery.scan(roots: roots, excluding: [], thorough: true) { _ in }
        XCTAssertEqual(result.found, [Discovery.canonical(root.path + "/scan/project")])
    }

    func testQuickModeAndExplicitOptIn() async throws {
        try await git("init", "Projects/app")
        try await git("init", "Projects/app/node_modules/dep")
        try await git("init", "Projects/app/.build/checkout")
        let quick = await Discovery.scan(roots: [root.path], excluding: []) { _ in }
        XCTAssertEqual(Set(quick.found), paths("Projects/app"))
        let complete = await Discovery.scan(roots: [root.path], excluding: [], thorough: true) { _ in }
        XCTAssertEqual(
            Set(complete.found), paths("Projects/app", "Projects/app/node_modules/dep", "Projects/app/.build/checkout"))
        let selected = await Discovery.scan(roots: [root.path + "/Projects/app/node_modules"], excluding: []) { _ in }
        XCTAssertEqual(Set(selected.found), paths("Projects/app/node_modules/dep"))
    }

    func testFirstProjectIsReportedBeforeScanningDeepTreesAndCancellationRetainsIt() async throws {
        try await git("init", "Projects")
        try await git("init", "Elsewhere")
        try await git("init", "Projects/child")
        let result = await Discovery.scan(roots: [root.path], excluding: []) { progress in
            if !progress.found.isEmpty {
                // Cancel synchronously at the first result so this doesn't depend on machine speed.
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        XCTAssertEqual(Set(result.found), paths("Projects"))
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.folder, "")
    }
}
