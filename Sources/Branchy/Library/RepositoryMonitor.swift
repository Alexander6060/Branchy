import CoreServices
import Foundation

// Coalesce directory events until the user's next refresh interval. Only keep
// repository IDs, even if a build touches thousands of files.
@MainActor
final class RepositoryMonitor {
    private var stream: FSEventStreamRef?
    private let events = Events()
    private var since = FSEventsGetCurrentEventId()
    private var lastScan = ContinuousClock.now
    private var unmonitored = Set<String>()

    final class Events {
        var roots: [String: Set<String>] = [:]
        var changed = Set<String>()
        var rescan = false

        func record(_ path: String, flags: FSEventStreamEventFlags) {
            let lost =
                kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged
                | kFSEventStreamEventFlagEventIdsWrapped | kFSEventStreamEventFlagUnmount
            if flags & UInt32(lost) != 0 {
                rescan = true
                return
            }
            // macOS supplies an arbitrary path when replay finishes.
            guard !rescan, flags & UInt32(kFSEventStreamEventFlagHistoryDone) == 0 else { return }
            for (id, folders) in roots where !changed.contains(id) {
                if folders.contains(where: { path == $0 || path.hasPrefix($0 + "/") || $0.hasPrefix(path + "/") }) {
                    changed.insert(id)
                }
            }
        }
    }

    func watch(_ repositories: [Repository], excluding exclusions: [String]) {
        let excluded = exclusions.map(Discovery.canonical)
        var roots = [String: Set<String>]()
        unmonitored.removeAll()
        for repo in repositories where !Discovery.isExcluded(repo.id, from: excluded) {
            for tree in repo.trees where !Discovery.isExcluded(tree.path, from: excluded) {
                guard tree.unavailable == nil, let identity = tree.identity else {
                    unmonitored.insert(repo.id)
                    continue
                }
                roots[repo.id, default: []].formUnion([identity.path, identity.admin, identity.common])
            }
        }
        guard roots != events.roots else { return }
        if let stream {
            since = max(since, FSEventStreamGetLatestEventId(stream))
            Self.stop(stream)
            self.stream = nil
        }
        events.roots = roots
        guard !roots.isEmpty else { return }
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(events).toOpaque(),
            retain: { UnsafeRawPointer(Unmanaged<Events>.fromOpaque($0!).retain().toOpaque()) },
            release: { Unmanaged<Events>.fromOpaque($0!).release() }, copyDescription: nil)
        let paths = Array(Set(roots.values.joined()))
        let options = kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagUseCFTypes
        guard
            let stream = FSEventStreamCreate(
                nil,
                { _, info, count, paths, flags, _ in
                    guard let info else { return }
                    let events = Unmanaged<Events>.fromOpaque(info).takeUnretainedValue()
                    guard let directories = Unmanaged<NSArray>.fromOpaque(paths).takeUnretainedValue() as? [String]
                    else {
                        events.rescan = true
                        return
                    }
                    for i in 0..<count { events.record(directories[i], flags: flags[i]) }
                }, &context, paths as CFArray, since, 0.5, UInt32(options))
        else { return }
        FSEventStreamSetDispatchQueue(stream, .main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return
        }
        self.stream = stream
    }

    func rescan() { events.rescan = true }

    func takeChanges() -> RefreshScope {
        defer { events.changed.removeAll() }
        if events.roots.isEmpty { return .projects(unmonitored) }
        // Recover from lost events, unsupported volumes and changes outside watched folders.
        guard stream != nil, !events.rescan, ContinuousClock.now - lastScan < .seconds(300) else {
            events.rescan = false
            lastScan = .now
            return .all
        }
        return .projects(events.changed.union(unmonitored))
    }

    private nonisolated static func stop(_ stream: FSEventStreamRef) {
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
    }

    deinit {
        if let stream { Self.stop(stream) }
    }
}
