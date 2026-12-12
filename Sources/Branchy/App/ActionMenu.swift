import SwiftUI

/// Share action definitions with right-click menus, while keeping explicit
/// in-window triggers and their rows in Branchy's palette.
struct ActionMenu<Actions: View, Label: View>: View {
    @ViewBuilder let content: () -> Actions
    @ViewBuilder let label: () -> Label
    @State private var presented = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button {
            presented.toggle()
        } label: {
            label().frame(minWidth: 24, minHeight: 25).contentShape(Rectangle())
        }
        .buttonStyle(.plain).modifier(HoverRow(selected: presented))
        .popover(isPresented: $presented) {
            VStack(alignment: .leading, spacing: 2, content: content)
                .buttonStyle(ActionRowStyle())
                .padding(7).frame(width: 267).background(Color.branchyCanvas)
                .onExitCommand { presented = false }
        }
        .onChange(of: enabled) { if !enabled { presented = false } }
    }
}

private struct ActionRowStyle: PrimitiveButtonStyle {
    @Environment(\.dismiss) private var close
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        Button {
            close()
            configuration.trigger()
        } label: {
            configuration.label
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(configuration.role == .destructive ? Color.branchyDanger : .primary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, minHeight: 29, alignment: .leading)
                .padding(.horizontal, 9).contentShape(Rectangle())
        }
        .buttonStyle(.plain).modifier(HoverRow()).opacity(enabled ? 1 : 0.52)
    }
}
