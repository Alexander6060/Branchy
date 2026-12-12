import SwiftUI
import XCTest

@testable import Branchy

final class CommitMessageTests: XCTestCase {
    func testSummaryCountsExtendedGraphemesAndRejectsLongerEdits() {
        let field = CommitMessage.Field.summary
        let summary = String(repeating: "é", count: 70) + "e\u{301}👩🏾‍💻"
        XCTAssertEqual(summary.count, 72)
        XCTAssertNil(field.issue(in: summary))
        XCTAssertNotNil(field.issue(in: summary + "!", replacing: summary))
        XCTAssertNotNil(field.issue(in: summary + " extra", replacing: "original"))
        XCTAssertFalse(CommitMessage(summary: summary + "!", details: "").isValid)
    }

    func testSingleLineSummaryAndNonemptySubmission() {
        for separator in ["\n", "\r", "\r\n", "\u{2028}", "\u{2029}", "\0"] {
            let value = "first" + separator + "second"
            XCTAssertNotNil(CommitMessage.Field.summary.issue(in: value, replacing: "first"))
            XCTAssertFalse(CommitMessage(summary: value, details: "description").isValid)
        }
        XCTAssertNil(CommitMessage.Field.summary.issue(in: "", replacing: "old"))
        XCTAssertFalse(CommitMessage(summary: "", details: "description").isValid)
        XCTAssertFalse(CommitMessage(summary: " \t ", details: "").isValid)
    }

    func testDescriptionAcceptsParagraphsButRejectsOversizedPastesAndNulls() {
        let details = "a\n\n" + String(repeating: "🌎", count: 3_997)
        XCTAssertTrue(CommitMessage(summary: "Subject", details: details).isValid)
        XCTAssertNil(CommitMessage.Field.description.issue(in: details, replacing: "draft"))
        XCTAssertNotNil(CommitMessage.Field.description.issue(in: details + "x", replacing: "draft"))
        XCTAssertFalse(CommitMessage(summary: "Subject", details: details + "x").isValid)
        XCTAssertFalse(CommitMessage(summary: "Subject", details: "before\0after").isValid)
    }

    func testExistingLongAmendmentIsRetainedAndCanBeShortened() {
        let summary = String(repeating: "s", count: 75)
        let details = String(repeating: "d", count: 4_002)
        let original = summary + "\n\n" + details
        var draft = CommitMessage(parsing: original)
        XCTAssertEqual(draft.text, original)
        XCTAssertFalse(draft.isValid)
        XCTAssertNil(CommitMessage.Field.summary.issue(in: String(summary.dropLast()), replacing: draft.summary))
        XCTAssertNil(CommitMessage.Field.description.issue(in: String(details.dropLast()), replacing: draft.details))
        XCTAssertNotNil(CommitMessage.Field.description.issue(in: details + "a", replacing: draft.details))
        draft.summary = String(draft.summary.dropLast(3))
        XCTAssertFalse(draft.isValid)
        draft.details = String(draft.details.dropLast(2))
        XCTAssertTrue(draft.isValid)
    }

    func testMessageRoundTripPreservesWhitespaceAndParagraphs() {
        let draft = CommitMessage(summary: "Subject", details: "\nBody\n\n  Details\n")
        XCTAssertEqual(CommitMessage(parsing: draft.text), draft)
        XCTAssertEqual(CommitMessage(parsing: "Subject\r\n\r\nBody").details, "Body")
        XCTAssertEqual(CommitMessage(parsing: "Subject\nBody").details, "Body")
        XCTAssertEqual(CommitMessage(parsing: "Subject").text, "Subject")
        XCTAssertFalse(CommitMessage(parsing: "").isValid)
    }

    @MainActor
    func testTextViewRejectsOverLimitReplacementsBeforeMutation() {
        var value = "Initial"
        var rejection: String?
        let input = CommitTextEditor(
            field: .summary, title: "Commit summary",
            text: Binding(get: { value }, set: { value = $0 }),
            rejection: Binding(get: { rejection }, set: { rejection = $0 }), focused: .constant(false))
        let coordinator = input.makeCoordinator()
        let editor = coordinator.editor
        editor.string = value
        let initialSelection = NSRange(location: 3, length: 2)
        editor.setSelectedRange(initialSelection)
        editor.insertText(String(repeating: "x", count: 73), replacementRange: initialSelection)
        XCTAssertNotNil(rejection)
        XCTAssertEqual(editor.string, "Initial")
        XCTAssertEqual(value, editor.string)
        XCTAssertEqual(editor.selectedRange(), initialSelection)
        editor.insertText("one\ntwo", replacementRange: initialSelection)
        XCTAssertEqual(editor.string, "Initial")
        editor.insertText("👩🏾‍💻", replacementRange: initialSelection)
        XCTAssertNil(rejection)
        XCTAssertEqual(editor.string, "Ini👩🏾‍💻al")
        XCTAssertEqual(value, editor.string)
    }

    @MainActor
    func testBodyEditorKeepsOverLimitAmendmentUndoable() {
        let original = String(repeating: "d", count: 4_002)
        var value = original
        let input = CommitTextEditor(
            field: .description, title: "Commit description",
            text: Binding(get: { value }, set: { value = $0 }),
            rejection: .constant(nil), focused: .constant(false))
        let coordinator = input.makeCoordinator()
        let editor = coordinator.editor
        editor.allowsUndo = true
        editor.string = original
        editor.insertText("added", replacementRange: NSRange(location: 9, length: 0))
        XCTAssertEqual(editor.string, original)
        editor.insertText("", replacementRange: NSRange(location: 8, length: 1))
        XCTAssertEqual(value.count, 4_001)
        coordinator.undo.undo()
        XCTAssertEqual(editor.string, original)
        XCTAssertEqual(value, original)
        coordinator.undo.redo()
        XCTAssertEqual(value.count, 4_001)
    }
}
