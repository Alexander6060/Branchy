import Foundation

enum BranchSearch {
    // A contiguous or exact match wins over an abbreviation. Within abbreviations
    // prefer word starts and short gaps, e.g. "ftc" for "feature/tidy-cache".
    static func score(_ candidate: String, query: String) -> Int? {
        let input = query.lowercased().filter { !$0.isWhitespace }
        guard !input.isEmpty else { return 0 }
        let name = candidate.lowercased()
        if name == input { return 1_000_000 }
        if name.hasPrefix(input) { return 500_000 - name.count }
        if let range = name.range(of: input) {
            return 250_000 - name.distance(from: name.startIndex, to: range.lowerBound)
        }
        var index = input.startIndex
        var boundary = true
        var previous = -1
        var rank = 0
        for (offset, char) in name.enumerated() {
            if char == input[index] {
                let distance = offset - previous
                rank += (boundary ? 18 : 0) + (distance == 1 ? 12 : -distance)
                previous = offset
                input.formIndex(after: &index)
                if index == input.endIndex { return rank }
            }
            boundary = !char.isLetter && !char.isNumber
        }
        return nil
    }

    static func matches(_ refs: [BranchRef], query: String) -> [BranchRef] {
        refs.compactMap { ref in score(ref.name, query: query).map { (ref, $0) } }
            .sorted { lhs, rhs in
                if lhs.0.remote != rhs.0.remote { return !lhs.0.remote }
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                return lhs.0.name.localizedStandardCompare(rhs.0.name) == .orderedAscending
            }.map(\.0)
    }
}
