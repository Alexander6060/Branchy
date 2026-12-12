import SwiftUI

// The menu extra owns its own scene so it remains usable with no workspace window.
struct StatusMenu: View {
    @EnvironmentObject private var library: Library
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if library.blockingDialog {
            Button("Open Branchy", action: reveal).buttonStyle(BranchyButton(.primary)).padding(16)
        } else {
            QuickMenu(location: .menuBar, reveal: reveal).task { library.start() }
        }
    }

    private func reveal() {
        dismiss()
        openWindow(value: WorkspaceSession.main)
        NSApp.activate()
    }
}
