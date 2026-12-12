import SwiftUI

struct CommitMessageField: View {
    private let field: CommitMessage.Field
    @Binding private var text: String
    @State private var focused = false
    @State private var rejection: String?

    init(_ field: CommitMessage.Field, text: Binding<String>) {
        self.field = field
        _text = text
    }

    private var title: String { field == .summary ? "Commit summary" : "Commit description" }

    var body: some View {
        let issue = rejection ?? field.issue(in: text)
        let stroke: Color = issue != nil ? .branchyDanger : focused ? .branchyAccent : .branchyLine
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                CommitTextEditor(field: field, title: title, text: $text, rejection: $rejection, focused: $focused)
                    .frame(height: field == .summary ? 17 : 54)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(field == .summary ? title : "Description (optional)")
                                .foregroundStyle(Color.branchyDetail).lineLimit(1).padding(.leading, 5)
                                .allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                Text(verbatim: "\(text.count)/\(field.limit)")
                    .font(.system(size: 11, weight: .medium)).monospacedDigit()
                    .foregroundStyle(issue != nil ? Color.branchyDanger : Color.branchyDetail)
                    .padding(.top, 2).fixedSize()
                    .accessibilityLabel("\(text.count) of \(field.limit) characters")
            }
            .padding(.vertical, 8).padding(.leading, 5).padding(.trailing, 9)
            .background(Color.branchyCanvas, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(stroke, lineWidth: focused ? 1.5 : 1))
            if let issue {
                Label(issue, systemImage: "exclamationmark.circle")
                    .font(.caption.weight(.medium)).foregroundStyle(Color.branchyDetail)
            }
        }
        .onChange(of: text) { rejection = nil }
    }
}
