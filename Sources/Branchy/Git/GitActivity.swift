import Foundation

/// A quit or updater relaunch must wait for both queued and running writes.
/// Reads (including periodic refreshes) never delay termination.
@MainActor
final class GitActivity {
    static let shared = GitActivity()
    private var writes = 0
    private var onIdle: (() -> Void)?

    func writing(_ operation: @Sendable () async throws -> String) async throws -> String {
        guard onIdle == nil else { throw BranchyError("Branchy is waiting to quit.") }
        writes += 1
        defer {
            writes -= 1
            if writes == 0, let finish = onIdle {
                onIdle = nil
                finish()
            }
        }
        return try await operation()
    }

    func deferQuitIfBusy(_ finish: @escaping () -> Void) -> Bool {
        guard writes > 0 else { return false }
        if onIdle == nil { onIdle = finish }
        return true
    }
}
