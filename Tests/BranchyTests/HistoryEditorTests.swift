import XCTest

@testable import Branchy

final class HistoryEditorTests: XCTestCase {
    @MainActor
    func testHistoryMatchesPreserveNamespaceAndPreferLocalRefs() {
        let refs = [
            HistoryRef(kind: .remote, name: "origin/main", target: "a"),
            HistoryRef(kind: .tag, name: "main", target: "b"),
            HistoryRef(kind: .local, name: "feat/main-menu", target: "c"),
            HistoryRef(kind: .local, name: "main", target: "d"),
        ]
        let groups = HistoryReferences.matching(refs, query: "MAIN")
        XCTAssertEqual(groups.map(\.kind), [.local, .remote, .tag])
        XCTAssertEqual(
            groups.flatMap { $0.refs.map(\.id) },
            ["refs/heads/main", "refs/heads/feat/main-menu", "refs/remotes/origin/main", "refs/tags/main"])
        XCTAssertEqual(HistoryReferences.matching(refs, query: "fmm").first?.refs, [refs[2]])
        XCTAssertTrue(HistoryReferences.matching(refs, query: "missing").isEmpty)
    }

    func testRewordOnlyValidatesReplacementMessages() throws {
        let longSummary = String(repeating: "é", count: 73)
        let longDetails = String(repeating: "🌱", count: 4_001)
        let original = longSummary + "\n\n" + longDetails
        var step = HistoryStep(id: "0123456789", message: original)
        try HistoryStep.validate([step])
        step.action = .reword
        XCTAssertThrowsError(try HistoryStep.validate([step]))
        XCTAssertEqual(step.message, original)
        step.draft.summary = String(longSummary.dropLast())
        XCTAssertThrowsError(try HistoryStep.validate([step]))
        XCTAssertEqual(step.draft.details, longDetails)
        step.draft.details = String(longDetails.dropLast())
        try HistoryStep.validate([step])
        XCTAssertEqual(step.message, String(longSummary.dropLast()) + "\n\n" + longDetails.dropLast())
        step.draft.summary = ""
        XCTAssertThrowsError(try HistoryStep.validate([step]))
        XCTAssertEqual(step.draft.details, String(longDetails.dropLast()))
    }
}
