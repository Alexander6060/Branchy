import ServiceManagement
import SwiftUI

struct Preferences: View {
    @EnvironmentObject var library: Library
    @AppStorage("showMenu") var showMenu = true
    @AppStorage("pinnedOnly") var pinnedOnly = false
    @AppStorage("showRemote") var showRemote = true
    @AppStorage("showBranches") var showBranches = true
    @AppStorage("appearance") var appearance = 0
    @AppStorage("interval") var interval = 30
    @AppStorage("editor") var editor = ""
    @AppStorage("terminal") var terminal = "com.apple.Terminal"
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var error: String?

    private enum Pane: String, CaseIterable {
        case general = "General"
        case menu = "Menu Bar"
        case discovery = "Discovery"
        case updates = "Updates"
    }
    @State private var pane: Pane = .general

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                BrandMark()
                Text("Branchy").font(.system(size: 17, weight: .bold, design: .rounded))
                Spacer()
                BranchyOptions(items: Pane.allCases, selection: $pane, title: \.rawValue)
            }.padding(.horizontal, 18).frame(height: 60).background(Color.branchyPanel)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch pane {
                    case .general: general
                    case .menu: menu
                    case .updates: UpdatePreferences()
                    case .discovery:
                        Text("Skip these folders when scanning and opening repositories.").foregroundStyle(
                            Color.branchyDetail)
                        ExclusionList()
                    }
                }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 588, height: 408)
        .toggleStyle(BranchyToggle(trailing: true)).buttonStyle(BranchyButton()).controlSize(.small)
        .background(Color.branchyCanvas)
    }

    @ViewBuilder private var general: some View {
        HStack {
            Text("Appearance")
            BranchyOptions(items: [0, 1, 2], selection: $appearance) { ["System", "Light", "Dark"][$0] }
        }
        HStack {
            Text("Refresh local status")
            BranchyOptions(items: [0, 15, 30, 60, 300], selection: $interval) {
                switch $0 {
                case 0: "Manual"
                case 60: "1 min"
                case 300: "5 min"
                default: "\($0) sec"
                }
            }
        }
        Toggle("Open at login", isOn: $login).onChange(of: login) {
            guard login != (SMAppService.mainApp.status == .enabled) else { return }
            do {
                if login { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                self.error = error.localizedDescription
                login = SMAppService.mainApp.status == .enabled
            }
        }
        if let error { Text(error).foregroundStyle(.red) }
        HStack {
            Text("Editor")
            Button(appName(editor) ?? "Choose App…") { chooseApp($editor) }
        }
        HStack {
            Text("Terminal")
            Button(appName(terminal) ?? "Choose App…") { chooseApp($terminal) }
        }
        LabeledContent("Git", value: Command.executable("git") ?? "Missing")
    }

    @ViewBuilder private var menu: some View {
        Toggle("Show Branchy in the menu bar", isOn: $showMenu)
        Text(
            "Quick Actions stays available after you close the workspace. Press ⌥⌘K while Branchy is active to open it from the keyboard."
        )
        .font(.callout).foregroundStyle(Color.branchyDetail).fixedSize(horizontal: false, vertical: true)
        Divider()
        Toggle("Only show pinned repositories", isOn: $pinnedOnly)
        Toggle("Include branches without worktrees", isOn: $showBranches)
        Toggle("Include remote branches", isOn: $showRemote)
        Text("Right-click a repository in the sidebar to pin it.")
            .foregroundStyle(Color.branchyDetail).font(.callout)
    }

    func appName(_ id: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.deletingPathExtension().lastPathComponent
    }
    func chooseApp(_ target: Binding<String>) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
            target.wrappedValue = id
        }
    }
}
