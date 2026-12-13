import Combine
import Foundation

@MainActor
final class HistorySession: ObservableObject {
    struct Target: Equatable, Sendable {
        let path: String
        let branch: String
        let revision: Int
        let focus: String?
    }

    private struct Position {
        let selected: String?
        let filter: HistoryFilter
        let count: Int
    }

    private static var positions: [String: Position] = [:]
    private var target: Target?
    @Published private(set) var displayed: Target?
    @Published private(set) var graph = HistoryGraph()
    @Published private(set) var error: String?
    @Published private var read: Task<Void, Never>?
    @Published var selected: String?
    @Published var filter = HistoryFilter() {
        didSet { reload() }
    }

    var loading: Bool { read != nil || displayed == nil }

    func show(_ next: Target) {
        let previous = target
        target = next
        if previous?.path != next.path {
            remember()
            filter = next.focus.map { HistoryFilter(ref: $0) } ?? Self.positions[next.path]?.filter ?? HistoryFilter()
        } else if previous?.focus != next.focus {
            filter = HistoryFilter(ref: next.focus ?? "")
        } else {
            reload()
        }
    }

    func close() {
        read?.cancel()
        read = nil
        target = nil
        remember()
    }

    private func remember() {
        guard let displayed, error == nil else { return }
        Self.positions[displayed.path] = Position(selected: selected, filter: graph.filter, count: graph.rows.count)
    }

    private func reload() {
        guard let target else { return }
        read?.cancel()
        let samePath = displayed?.path == target.path
        let sameQuery = samePath && graph.filter == filter
        let saved = !samePath && target.focus == nil ? Self.positions[target.path] : nil
        let savedCount = saved?.filter == filter ? (saved?.count ?? 0) : 0
        let limit = max(HistoryGraph.pageSize, sameQuery ? graph.rows.count : 0, savedCount)
        let debounce = samePath && !sameQuery && filter.omitsCommits

        // Start Git while the main thread lays out the workspace.
        read = Task.detached(priority: .userInitiated) { [weak self, filter] in
            let outcome: Result<HistoryGraph, Error>
            do {
                if debounce { try await Task.sleep(for: .milliseconds(180)) }
                try Task.checkCancellation()
                outcome = .success(try await HistoryGraph.read(at: target.path, filter: filter, limit: limit))
            } catch { outcome = .failure(error) }
            await self?.apply(outcome, sameQuery: sameQuery, saved: saved?.selected)
        }
    }

    private func apply(_ outcome: Result<HistoryGraph, Error>, sameQuery: Bool, saved: String?) {
        guard !Task.isCancelled else { return }
        switch outcome {
        case .success(let result):
            let retained = result.entry(sameQuery ? selected : saved)
            let current = result.filter.ref.isEmpty ? result.entry(result.tips.head) : nil
            selected = retained?.id ?? current?.id ?? result.rows.first?.id
            graph = result
            error = nil
        case .failure(let error):
            self.error = error.localizedDescription
            graph = HistoryGraph()
        }
        displayed = target
        read = nil
    }

    func more() async {
        guard let displayed, !loading, graph.filter == filter else { return }
        let id = graph.id
        do {
            let result = try await graph.nextPage(at: displayed.path)
            guard !Task.isCancelled, !loading, graph.id == id else { return }
            graph = result
        } catch {
            if !Task.isCancelled && !loading && graph.id == id { self.error = error.localizedDescription }
        }
    }
}
