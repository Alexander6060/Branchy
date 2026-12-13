import CoreServices
import XCTest

@testable import Branchy

final class QuickActionTests: XCTestCase {
    private var folder: URL!
    private var path: String { folder.appendingPathComponent("Local").path }
    private var remote: String { folder.appendingPathComponent("Remote.git").path }

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await git("init", "-b", "main")
        try await git("config", "core.hooksPath", "/dev/null")
        try await git("config", "user.name", "Branchy Tests")
        try await git("config", "user.email", "test@example.invalid")
        try await git("config", "commit.gpgSign", "false")
        try await git("init", "--bare", "-b", "main", remote)
        try await git("remote", "add", "origin", remote)
        try await git("commit", "--allow-empty", "-m", "Base")
    }

    override func tearDownWithError() throws {
        if let folder { try FileManager.default.removeItem(at: folder) }
    }

    @discardableResult private func git(_ args: String...) async throws -> String {
        try await Git.line(args, at: path)
    }

    private func load() async throws -> Repository { try await Repository.load(path: path, exclusions: []) }

    @MainActor private func finish(_ library: Library) async throws {
        let deadline = ContinuousClock.now + .seconds(15)
        while library.working && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(library.working)
    }

    func testRepositoryEventsCoalesceWorktreesAndIgnoreHistoryMarkers() {
        let events = RepositoryMonitor.Events()
        events.roots = ["one": ["/repo", "/shared/git", "/linked"], "two": ["/repo-other"]]
        events.record("/repo", flags: UInt32(kFSEventStreamEventFlagHistoryDone))
        events.record("/repo-copy/src/", flags: 0)
        XCTAssertTrue(events.changed.isEmpty)
        events.record("/linked/subdirectory/", flags: 0)
        XCTAssertEqual(events.changed, ["one"])
        events.changed.removeAll()
        events.record("/shared/git/refs/", flags: 0)
        events.record("/repo/src/", flags: 0)
        XCTAssertEqual(events.changed, ["one"])
        events.record("/repo-other", flags: 0)
        XCTAssertEqual(events.changed, ["one", "two"])
        XCTAssertFalse(events.rescan)
        events.record("/repo", flags: UInt32(kFSEventStreamEventFlagMustScanSubDirs))
        XCTAssertTrue(events.rescan)
    }

    @MainActor func testMonitorSkipsExcludedWorktreesButRetriesUnavailableOnes() async throws {
        let linked = folder.appendingPathComponent("Linked").path
        try await git("worktree", "add", "-b", "topic", linked)
        let repo = try await Repository.load(path: path, exclusions: [linked])
        XCTAssertNotNil(repo.trees.last?.unavailable)
        let monitor = RepositoryMonitor()
        monitor.watch([repo], excluding: [linked])
        XCTAssertEqual(monitor.takeChanges(), .projects([]))
        monitor.watch([repo], excluding: [])
        XCTAssertEqual(monitor.takeChanges(), .projects([repo.id]))
        monitor.watch([repo], excluding: [folder.path])
        XCTAssertEqual(monitor.takeChanges(), .projects([]))
    }

    @MainActor func testRestoreOpensSelectedLinkedCheckoutFirstAndPreservesNavigation() async throws {
        let keys = ["roots", "rootIdentities", "selection"]
        let defaults = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer {
            for (key, value) in defaults { UserDefaults.standard.set(value, forKey: key) }
            CheckoutAccess.shared.sync([], excluding: [])
        }
        let linked = folder.appendingPathComponent("Linked").path
        let other = folder.appendingPathComponent("Other").path
        try await git("worktree", "add", "-b", "topic", linked)
        try await git("init", "-b", "main", other)
        let original = Library()
        original.add([other, path])
        try await waitForLoad(original)
        let checkout = Discovery.canonical(linked)
        original.select(checkout)
        let restored = Library(restore: true)
        var snapshots = [[String]]()
        let observation = restored.$repositories.sink { projects in
            snapshots.append(projects.map(\.name))
            if projects.count == 1 { restored.select(checkout, page: .changes) }
        }
        try await waitForLoad(restored)
        observation.cancel()
        XCTAssertEqual(snapshots, [[], ["Local"], ["Other", "Local"]])
        XCTAssertEqual(restored.tree?.branch, "topic")
        XCTAssertEqual(restored.page, .changes)
        XCTAssertEqual(UserDefaults.standard.stringArray(forKey: "roots"), original.repositories.map(\.defaultPath))
    }

    @MainActor private func waitForLoad(_ library: Library) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while library.loading && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertFalse(library.loading)
    }

    @MainActor private func waitForRefresh(_ library: Library, after previous: Date?) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while library.lastRefresh == previous && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertNotEqual(library.lastRefresh, previous)
    }

    @MainActor func testExcludingAnotherProjectDuringWriteRefreshesBoth() async throws {
        let keys = ["roots", "rootIdentities", "selection", "exclusions"]
        let defaults = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer {
            for (key, value) in defaults { UserDefaults.standard.set(value, forKey: key) }
            CheckoutAccess.shared.sync([], excluding: [])
        }
        let other = folder.appendingPathComponent("Other").path
        try await git("init", "-b", "main", other)
        let library = Library()
        library.add([path, other])
        try await waitForLoad(library)
        let previous = library.lastRefresh
        var action = RepoAction(.branch, try XCTUnwrap(library.tree))
        action.name = "topic"
        library.perform(action)
        XCTAssertTrue(library.working)
        library.exclusions = [other]
        try await finish(library)
        try await waitForRefresh(library, after: previous)
        XCTAssertNil(library.failure)
        XCTAssertNotNil(library.current?.localBranch("topic"))
        XCTAssertNotNil(library.repositories.last?.trees.first?.unavailable)
    }

    @MainActor func testRefreshOfAnotherRepositoryLeavesSelectionAndUpdatesPinnedRows() async throws {
        let keys = ["roots", "rootIdentities", "selection", "pinned"]
        let defaults = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer {
            for (key, value) in defaults { UserDefaults.standard.set(value, forKey: key) }
            CheckoutAccess.shared.sync([], excluding: [])
        }
        let other = folder.appendingPathComponent("Other").path
        try await git("init", "-b", "main", other)
        let library = Library()
        library.add([path, other])
        try await waitForRefresh(library, after: nil)
        let second = try XCTUnwrap(library.repositories.last)
        XCTAssertEqual(library.ordered.map(\.name), ["Local", "Other"])
        library.pinned = [second.id]
        XCTAssertEqual(library.ordered.first?.name, "Other")

        try Data("edit".utf8).write(to: URL(fileURLWithPath: other + "/notes"))
        try Data("edit".utf8).write(to: URL(fileURLWithPath: path + "/notes"))
        var previous = library.lastRefresh
        library.refresh(.containing(second.defaultPath))
        try await waitForRefresh(library, after: previous)
        XCTAssertEqual(library.current?.name, "Local")
        XCTAssertEqual(library.tree?.changes, 0)
        XCTAssertEqual(library.ordered.first?.trees.first?.changes, 1)
        XCTAssertEqual(library.revision, 0)

        previous = library.lastRefresh
        library.refresh(.all)
        try await waitForRefresh(library, after: previous)
        XCTAssertEqual(library.tree?.changes, 1)
        XCTAssertEqual(library.revision, 1)
    }

    @MainActor func testOneRemotePublishesImmediatelyAndReportsProgress() async throws {
        let repo = try await load()
        let library = Library()
        library.push(repo, from: repo.trees[0])
        XCTAssertTrue(library.working)
        XCTAssertTrue(library.message.contains("main"))
        try await finish(library)
        XCTAssertNil(library.sheet)
        XCTAssertNil(library.failure)
        XCTAssertTrue(library.message.contains("completed"))
        let upstream = try await git("rev-parse", "--abbrev-ref", "@{upstream}")
        let tip = try await git("-C", remote, "rev-parse", "main")
        XCTAssertEqual(upstream, "origin/main")
        XCTAssertEqual(tip, repo.trees[0].head)
    }

    @MainActor func testExplicitUpstreamModePushesSelectedBranchToItsDifferentlyNamedUpstream() async throws {
        try await git("config", "push.default", "upstream")
        try await git("push", "-u", "origin", "main:stable")
        try await git("commit", "--allow-empty", "-m", "To publish")
        let selected = try await git("rev-parse", "HEAD")
        try await git("switch", "-c", "other")
        try await git("commit", "--allow-empty", "-m", "Local only")
        try await git("remote", "add", "another", folder.appendingPathComponent("Other.git").path)
        let repo = try await load()
        let library = Library()
        library.push(repo, from: repo.trees[0], branch: "main")
        try await finish(library)
        XCTAssertNil(library.sheet)
        XCTAssertNil(library.failure)
        XCTAssertTrue(library.message.contains("main"))
        let refs = try await git("-C", remote, "for-each-ref", "--format=%(refname) %(objectname)", "refs/heads")
        XCTAssertEqual(refs, "refs/heads/stable \(selected)")
    }

    @MainActor func testDifferentUpstreamNameRequiresReviewUnlessExplicitlyConfigured() async throws {
        try await git("push", "-u", "origin", "main")
        let original = try await git("rev-parse", "HEAD")
        try await git("switch", "-c", "experiment", "--track", "origin/main")
        try await git("commit", "--allow-empty", "-m", "Private")
        let repo = try await load()
        let library = Library()
        var modes: [String?] = ["simple", "current", "matching", "nothing"]
        // A developer's global setting can override Git's implicit simple mode.
        if (try? await git("config", "--get", "push.default")) == nil { modes.insert(nil, at: 0) }
        for mode in modes {
            if let mode { try await git("config", "push.default", mode) }
            library.sheet = nil
            library.push(repo, from: repo.trees[0])
            try await finish(library)
            let refs = try await git("-C", remote, "for-each-ref", "--format=%(refname) %(objectname)", "refs/heads")
            XCTAssertEqual(refs, "refs/heads/main \(original)")
            XCTAssertNil(library.failure)
            guard case .action(let push) = library.sheet else {
                return XCTFail("Expected a destination choice for \(mode ?? "implicit simple")")
            }
            XCTAssertEqual(push.kind, .push)
            XCTAssertEqual(push.source, "experiment")
            XCTAssertEqual(push.name, "main")
        }
    }

    @MainActor func testAmbiguousPushRequiresExplicitDestination() async throws {
        try await git("remote", "add", "fork", folder.appendingPathComponent("Fork.git").path)
        var repo = try await load()
        let library = Library()
        library.push(repo, from: repo.trees[0])
        guard case .action(let publish) = library.sheet else { return XCTFail("Expected a remote choice") }
        XCTAssertEqual(publish.kind, .publish)
        XCTAssertEqual(publish.expectedObject, repo.trees[0].head)
        XCTAssertFalse(library.working)
        library.sheet = nil
        try await git("push", "-u", "origin", "main")
        let original = try await git("rev-parse", "HEAD")
        try await git("commit", "--allow-empty", "-m", "Private")
        try await git("config", "branch.main.pushRemote", "fork")
        repo = try await load()
        library.push(repo, from: repo.trees[0])
        try await finish(library)
        guard case .action(let push) = library.sheet else { return XCTFail("Expected a remote choice") }
        XCTAssertEqual(push.kind, .push)
        XCTAssertNil(library.failure)
        let tip = try await git("-C", remote, "rev-parse", "main")
        XCTAssertEqual(tip, original)
    }

    @MainActor func testStaleHeadAndMultiplePushURLsNeverPublish() async throws {
        let stale = try await load()
        try await git("commit", "--allow-empty", "-m", "Private")
        let library = Library()
        library.push(stale, from: stale.trees[0])
        try await finish(library)
        XCTAssertTrue(library.failure?.contains("HEAD changed") == true)
        XCTAssertTrue(library.message.contains("failed"))
        library.failure = nil
        try await git("remote", "set-url", "--add", "--push", "origin", remote)
        try await git("remote", "set-url", "--add", "--push", "origin", remote)
        let updated = try await load()
        library.push(updated, from: updated.trees[0])
        try await finish(library)
        XCTAssertTrue(library.failure?.contains("single push URL") == true)
        let refs = try await git("-C", remote, "branch", "--list")
        XCTAssertTrue(refs.isEmpty)
    }

    @MainActor func testPullFastForwardsOnlyTheTrackedBranch() async throws {
        try await git("push", "-u", "origin", "main:stable")
        try await git("config", "branch.main.mergeOptions", "--squash")
        let before = try await load()
        try await git("switch", "-c", "other")
        try await git("commit", "--allow-empty", "-m", "Advance")
        let advanced = try await git("rev-parse", "HEAD")
        try await git("push", "origin", "HEAD:stable")
        try await git("switch", "main")
        try await git("update-ref", "refs/remotes/origin/stable", before.trees[0].head)
        let library = Library()
        library.pull(before, into: before.trees[0])
        XCTAssertTrue(library.working)
        try await finish(library)
        XCTAssertNil(library.sheet)
        XCTAssertNil(library.failure)
        let tip = try await git("rev-parse", "HEAD")
        XCTAssertEqual(tip, advanced)
    }

    @MainActor func testChangedTrackingAndDeletedUpstreamDoNotUseStaleTip() async throws {
        try await git("push", "-u", "origin", "main")
        let repo = try await load()
        try await git("switch", "-c", "other")
        try await git("commit", "--allow-empty", "-m", "Stale remote tip")
        try await git("push", "origin", "HEAD:main", "HEAD:other")
        try await git("switch", "main")
        try await git("branch", "--set-upstream-to=origin/other")
        let library = Library()
        library.pull(repo, into: repo.trees[0])
        try await finish(library)
        XCTAssertNotNil(library.failure)
        library.failure = nil
        try await git("branch", "--set-upstream-to=origin/main")
        try await git("-C", remote, "update-ref", "-d", "refs/heads/main")
        library.pull(repo, into: repo.trees[0])
        try await finish(library)
        XCTAssertNotNil(library.failure)
        let tip = try await git("rev-parse", "HEAD")
        XCTAssertEqual(tip, repo.trees[0].head)
    }

    @MainActor func testChangedTrackingCannotRedirectPushOrPublish() async throws {
        let unpublished = try await load()
        try await git("push", "-u", "origin", "main:stable")
        let library = Library()
        library.push(unpublished, from: unpublished.trees[0])
        try await finish(library)
        XCTAssertNotNil(library.failure)
        library.failure = nil
        try await git("commit", "--allow-empty", "-m", "Private")
        let tracked = try await load()
        try await git("config", "branch.main.merge", "refs/heads/other")
        library.push(tracked, from: tracked.trees[0])
        try await finish(library)
        XCTAssertNotNil(library.failure)
        let refs = try await git("-C", remote, "for-each-ref", "--format=%(refname) %(objectname)", "refs/heads")
        XCTAssertEqual(refs, "refs/heads/stable \(unpublished.trees[0].head)")
    }

    @MainActor func testDivergedHistoryAndLocalEditsArePreserved() async throws {
        try await git("push", "-u", "origin", "main")
        try await git("switch", "-c", "other")
        try await git("commit", "--allow-empty", "-m", "Remote")
        try await git("push", "origin", "HEAD:main")
        let remoteTip = try await git("rev-parse", "HEAD")
        try await git("switch", "main")
        let clean = try await load()
        let draft = path + "/notes"
        try "draft".write(toFile: draft, atomically: true, encoding: .utf8)
        let library = Library()
        library.pull(clean, into: clean.trees[0])
        try await finish(library)
        XCTAssertTrue(library.failure?.contains("Commit or stash") == true)
        XCTAssertEqual(try String(contentsOfFile: draft, encoding: .utf8), "draft")
        try await git("add", "notes")
        try await git("commit", "-m", "Local")
        let diverged = try await load()
        library.failure = nil
        library.pull(diverged, into: diverged.trees[0])
        try await finish(library)
        XCTAssertNotNil(library.failure)
        library.failure = nil
        library.push(diverged, from: diverged.trees[0])
        try await finish(library)
        XCTAssertNotNil(library.failure)
        let local = try await git("rev-parse", "HEAD")
        let upstream = try await git("-C", remote, "rev-parse", "main")
        XCTAssertEqual(local, diverged.trees[0].head)
        XCTAssertEqual(upstream, remoteTip)
    }
}
