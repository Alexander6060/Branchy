import SwiftUI

// Dialogs declared inside split panes share a single, window-sized backdrop.
// The originating view owns the presentation binding and the draft state.
private struct DialogRequest {
    let id: AnyHashable
    let view: AnyView
    let close: () -> Void
}

private enum DialogKey: PreferenceKey {
    static var defaultValue: DialogRequest? { nil }
    static func reduce(value: inout DialogRequest?, nextValue: () -> DialogRequest?) {
        if let next = nextValue() { value = next }
    }
}

private enum DismissBlocked: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct CloseDialogKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

extension EnvironmentValues {
    var closeBranchyDialog: () -> Void {
        get { self[CloseDialogKey.self] }
        set { self[CloseDialogKey.self] = newValue }
    }
}

extension View {
    func branchyDialog<Item: Identifiable, Panel: View>(
        item: Binding<Item?>, @ViewBuilder content: (Item) -> Panel
    ) -> some View {
        let request = item.wrappedValue.map { current in
            DialogRequest(id: current.id, view: AnyView(content(current))) {
                if item.wrappedValue?.id == current.id { item.wrappedValue = nil }
            }
        }
        return transformPreference(DialogKey.self) { if let request, $0 == nil { $0 = request } }
    }

    func branchyDialog<Panel: View>(
        isPresented: Binding<Bool>, @ViewBuilder content: () -> Panel
    ) -> some View {
        let request =
            isPresented.wrappedValue
            ? DialogRequest(id: ObjectIdentifier(Panel.self), view: AnyView(content())) {
                isPresented.wrappedValue = false
            } : nil
        return transformPreference(DialogKey.self) { if let request, $0 == nil { $0 = request } }
    }

    func branchyDismissDisabled(_ disabled: Bool) -> some View {
        preference(key: DismissBlocked.self, value: disabled)
    }

    func branchyDialogHost(active: Binding<Bool>) -> some View {
        disabled(active.wrappedValue)
            .accessibilityHidden(active.wrappedValue)
            .overlayPreferenceValue(DialogKey.self) { dialog in
                if let dialog {
                    DialogLayer(dialog: dialog).id(dialog.id)
                }
            }
            .onPreferenceChange(DialogVisible.self) { active.wrappedValue = $0 }
    }
}

private enum DialogVisible: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

private struct DialogLayer: View {
    let dialog: DialogRequest
    @State private var blocked = false
    var body: some View {
        ZStack {
            Color.black.opacity(0.32)
                .ignoresSafeArea().onTapGesture { if !blocked { dialog.close() } }
                .accessibilityHidden(true)
            dialog.view
                .environment(\.closeBranchyDialog, dialog.close)
                .background(Color.branchyCanvas)
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .shadow(color: .black.opacity(0.23), radius: 28, y: 13)
                .padding(15)
                .onPreferenceChange(DismissBlocked.self) { blocked = $0 }
                .onExitCommand { if !blocked { dialog.close() } }
        }
        .background { if blocked { PreventWindowClose().frame(width: 0, height: 0) } }
        .preference(key: DialogVisible.self, value: true)
    }
}

// Block the window close command as well as the backdrop while a dialog is
// writing. Restore the existing button state on detachment, including errors.
private struct PreventWindowClose: NSViewRepresentable {
    final class GuardView: NSView {
        private weak var closeButton: NSButton?
        override func viewWillMove(toWindow window: NSWindow?) {
            super.viewWillMove(toWindow: window)
            closeButton?.isEnabled = true
            closeButton = nil
            if let button = window?.standardWindowButton(.closeButton), button.isEnabled {
                closeButton = button
                button.isEnabled = false
            }
        }
    }
    func makeNSView(context: Context) -> GuardView { GuardView() }
    func updateNSView(_ view: GuardView, context: Context) {}
}

struct BranchyNotice: View {
    @Environment(\.closeBranchyDialog) private var close
    let title: String
    let message: String
    var body: some View {
        BranchyConfirmation(
            title: title, message: message, action: "OK", destructive: false, cancel: nil, confirm: close)
    }
}

struct BranchyConfirmation: View {
    let title: String
    let message: String
    let action: String
    let destructive: Bool
    let cancel: (() -> Void)?
    let confirm: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(title, systemImage: destructive ? "exclamationmark.triangle" : "info.circle")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(destructive ? Color.branchyDanger : .branchyAccent)
            ViewThatFits(in: .vertical) {
                detail.fixedSize(horizontal: false, vertical: true)
                ScrollView { detail }
            }.frame(maxHeight: 280, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                if let cancel { Button("Cancel", action: cancel).keyboardShortcut(.cancelAction) }
                Button(action, action: confirm)
                    .buttonStyle(BranchyButton(destructive ? .destructive : .primary))
                    .keyboardShortcut(destructive ? .none : .defaultAction)
            }
        }.buttonStyle(BranchyButton()).padding(22).frame(width: 470)
    }

    private var detail: some View {
        Text(message).foregroundStyle(Color.branchyDetail).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
