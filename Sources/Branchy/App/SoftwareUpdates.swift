import Combine
import Sparkle
import SwiftUI

/// Own one update session for the entire app, including menu-bar-only use.
/// Sparkle persists its settings and can also change them in its update dialog.
@MainActor
final class SoftwareUpdates: ObservableObject {
    private let controller: SPUStandardUpdaterController?
    @Published private(set) var canCheck = false
    @Published private(set) var lastCheck: Date?
    @Published private(set) var startupError: String?
    private var observers = Set<AnyCancellable>()

    init() {
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else {
            controller = nil
            startupError = "Open the packaged Branchy.app to check for updates."
            return
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
        self.controller = controller
        let updater = controller.updater
        do {
            try updater.start()
        } catch {
            startupError = error.localizedDescription
            return
        }
        updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        updater.publisher(for: \.sessionInProgress)
            .map { [weak updater] _ in updater?.lastUpdateCheckDate }.assign(to: &$lastCheck)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .merge(with: updater.publisher(for: \.automaticallyDownloadsUpdates))
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &observers)
    }

    var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    var installsAutomatically: Bool {
        get { checksAutomatically && controller?.updater.automaticallyDownloadsUpdates == true }
        set { controller?.updater.automaticallyDownloadsUpdates = newValue }
    }

    func check() {
        guard canCheck else { return }
        controller?.updater.checkForUpdates()
    }
}

struct UpdatePreferences: View {
    @EnvironmentObject private var updates: SoftwareUpdates

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
                Text("Branchy \(version ?? "")").font(.title3.weight(.semibold))
                if let checked = updates.lastCheck {
                    Text("Last checked \(checked.formatted(date: .abbreviated, time: .shortened))")
                        .foregroundStyle(Color.branchyDetail)
                }
            }
            Spacer()
            Button("Check for Updates…", action: updates.check)
                .buttonStyle(BranchyButton(.primary)).controlSize(.regular).disabled(!updates.canCheck)
        }
        Divider()
        if let error = updates.startupError {
            Text(error).foregroundStyle(Color.branchyDanger)
        } else {
            Toggle("Check for updates daily", isOn: $updates.checksAutomatically)
            Toggle("Download and install updates automatically", isOn: $updates.installsAutomatically)
                .disabled(!updates.checksAutomatically)
            Text(explanation)
                .font(.callout).foregroundStyle(Color.branchyDetail)
                .fixedSize(horizontal: false, vertical: true)
        }
        Link("Release notes ↗", destination: URL(string: "https://github.com/Alexander6060/Branchy/releases")!)
            .foregroundStyle(Color.branchyAccent)
    }

    private var explanation: String {
        if !updates.checksAutomatically { return "Use Check for Updates whenever you want to look for a new version." }
        if !updates.installsAutomatically { return "Branchy will ask before downloading a new version." }
        return
            "Branchy verifies each update and installs it when you quit with ⌘Q. Closing the window keeps Branchy running."
    }
}
