import Foundation

struct BranchQuery {
    private let input: [Character]
    private let ascii: [UInt8]?

    init(_ query: String) {
        let normalised = query.lowercased().filter { !$0.isWhitespace }
        input = Array(normalised)
        ascii = normalised.utf8.allSatisfy { $0 < 128 } ? Array(normalised.utf8) : nil
    }

    var isEmpty: Bool { input.isEmpty }

    // A contiguous or exact match wins over an abbreviation. Within abbreviations
    // prefer word starts and short gaps, e.g. "ftc" for "feature/tidy-cache".
    func score(_ candidate: String) -> Int? {
        guard !isEmpty else { return 0 }
        let name = candidate.lowercased()
        if let ascii, name.utf8.allSatisfy({ $0 < 128 }) {
            return score(name.utf8, matching: ascii) { byte in
                !(UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
                    && !(UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
            }
        }
        return score(name, matching: input) { !$0.isLetter && !$0.isNumber }
    }

    private func score<C: Collection>(
        _ name: C, matching pattern: [C.Element], isBoundary: (C.Element) -> Bool
    ) -> Int? where C.Element: Equatable {
        var index = 0
        var boundary = true
        var previous = -1
        var rank = 0
        for (offset, position) in name.indices.enumerated() {
            let char = name[position]
            if char == pattern[0], name[position...].starts(with: pattern) {
                if offset > 0 { return 250_000 - offset }
                return name.count == pattern.count ? 1_000_000 : 500_000 - name.count
            }
            // A contiguous match later in the name can still beat a complete abbreviation.
            if index < pattern.count, char == pattern[index] {
                let distance = offset - previous
                rank += (boundary ? 18 : 0) + (distance == 1 ? 12 : -distance)
                previous = offset
                index += 1
            }
            boundary = isBoundary(char)
        }
        return index == pattern.count ? rank : nil
    }
}

struct BranchSearch: Sendable {
    let refs: [BranchRef]
    private let ordered: [BranchRef]

    // Sort off the main actor once per set of refs. Stable score sorting keeps
    // the same natural name order for ties without repeating locale comparisons.
    init(_ refs: [BranchRef]) async {
        self.refs = refs
        ordered = refs.sorted {
            if $0.remote != $1.remote { return !$0.remote }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }

    func matches(query: String) -> [BranchRef] {
        let search = BranchQuery(query)
        guard !search.isEmpty else { return ordered }
        return ordered.compactMap { ref in search.score(ref.name).map { (ref, $0) } }
            .sorted { lhs, rhs in
                if lhs.0.remote != rhs.0.remote { return !lhs.0.remote }
                return lhs.1 > rhs.1
            }.map(\.0)
    }
}
