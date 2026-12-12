import Foundation

/// Limits apply to the visible message, independent of its UTF-8 representation.
struct CommitMessage: Hashable, Sendable {
    enum Field {
        case summary, description

        var limit: Int { self == .summary ? 72 : 4_000 }

        // Old drafts and amendments can already exceed the limit. Allow those
        // to shrink without silently truncating the author's existing text.
        func issue(in value: String, replacing old: String? = nil) -> String? {
            if value.utf8.contains(0) { return "Remove null characters" }
            if self == .summary && value.contains(where: \.isNewline) { return "Use a single line" }
            let count = value.count
            if count > limit, count >= (old?.count ?? 0) { return "Limit of \(limit) characters" }
            return nil
        }
    }

    var summary: String
    var details: String

    init(summary: String, details: String) {
        self.summary = summary
        self.details = details
    }

    init(parsing message: String) {
        let parts = message.split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        summary = parts.first.map(String.init) ?? ""
        let body = parts.dropFirst().first ?? ""
        details = String(body.first?.isNewline == true ? body.dropFirst() : body)
    }

    var isValid: Bool {
        !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && Field.summary.issue(in: summary) == nil && Field.description.issue(in: details) == nil
    }

    var text: String { details.isEmpty ? summary : summary + "\n\n" + details }
}
