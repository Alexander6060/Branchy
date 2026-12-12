import SwiftUI

// A SwiftUI text binding can reject a value after the Mac field editor already
// displayed it. Validate the whole edit before AppKit changes text or selection.
struct CommitTextEditor: NSViewRepresentable {
    let field: CommitMessage.Field
    let title: String
    @Binding var text: String
    @Binding var rejection: String?
    @Binding var focused: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = field == .description
        scroll.autohidesScrollers = true
        let editor = context.coordinator.editor
        editor.isRichText = false
        editor.drawsBackground = false
        editor.focusRingType = .none
        editor.font = .systemFont(ofSize: NSFont.systemFontSize)
        editor.textColor = .labelColor
        editor.insertionPointColor = NSColor(Color.branchyAccent)
        editor.allowsUndo = true
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.autoresizingMask = [.width, .height]
        editor.isVerticallyResizable = field == .description
        editor.isHorizontallyResizable = field == .summary
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.containerSize = editor.maxSize
        editor.textContainer?.widthTracksTextView = field == .description
        editor.setAccessibilityLabel(title)
        scroll.documentView = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.input = self
        let editor = context.coordinator.editor
        editor.isEditable = context.environment.isEnabled
        if !editor.hasMarkedText(), !editor.string.utf8.elementsEqual(text.utf8) {
            // Draft changes (amend, checkout, successful commit) start a new
            // undo history. Ordinary keystrokes never reassign editor.string.
            context.coordinator.undo.removeAllActions()
            editor.string = text
            editor.scrollRangeToVisible(NSRange(location: 0, length: 0))
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var input: CommitTextEditor
        let editor = NSTextView()
        let undo = UndoManager()

        init(_ input: CommitTextEditor) {
            self.input = input
            super.init()
            editor.delegate = self
            // AppKit can restore undo records directly in the text storage
            // without sending the usual editing notification.
            for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
                NotificationCenter.default.addObserver(
                    self, selector: #selector(textDidChange(_:)), name: name, object: undo)
            }
        }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textView(
            _ view: NSTextView, shouldChangeTextInRanges ranges: [NSValue], replacementStrings strings: [String]?
        ) -> Bool {
            guard let strings, !undo.isUndoing, !undo.isRedoing else { return true }
            let proposal = NSMutableString(string: view.string)
            for (range, replacement) in zip(ranges, strings).reversed() {
                proposal.replaceCharacters(in: range.rangeValue, with: replacement)
            }
            let issue = input.field.issue(in: proposal as String, replacing: view.string)
            input.rejection = issue
            return issue == nil
        }

        func textDidChange(_ notification: Notification) {
            guard !editor.hasMarkedText() else { return }
            input.text = editor.string
            input.rejection = nil
        }

        func textDidBeginEditing(_ notification: Notification) { input.focused = true }

        func textDidEndEditing(_ notification: Notification) {
            input.focused = false
            input.rejection = nil
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            if selector == #selector(NSResponder.insertBacktab(_:)) {
                view.window?.selectPreviousKeyView(view)
                return true
            }
            if selector == #selector(NSResponder.insertTab(_:))
                || (input.field == .summary && selector == #selector(NSResponder.insertNewline(_:)))
            {
                view.window?.selectNextKeyView(view)
                return true
            }
            return false
        }
    }
}
