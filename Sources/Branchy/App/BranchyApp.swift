import SwiftUI

// Reopening the menu or a command targets the same workspace, even after ⌘W.
enum WorkspaceSession: String, Codable { case main }

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let deferred = GitActivity.shared.deferQuitIfBusy { sender.reply(toApplicationShouldTerminate: true) }
        return deferred ? .terminateLater : .terminateNow
    }
}

@main
struct BranchyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var updates = SoftwareUpdates()
    @StateObject private var library = Library()
    @State private var quickActions = false
    @Environment(\.openWindow) private var openWindow
    @AppStorage("showMenu") private var showMenu = true
    @AppStorage("appearance") private var appearance = 0
    @AppStorage("interval") private var interval = 30

    var body: some Scene {
        WindowGroup("Branchy", id: "workspace", for: WorkspaceSession.self) { _ in
            Workspace(quickActions: $quickActions)
                .branchyDialogHost(active: $library.blockingDialog)
                .disabled(quickActions)
                .accessibilityHidden(quickActions)
                .overlay(alignment: .top) {
                    if quickActions {
                        Color.black.opacity(0.12).ignoresSafeArea()
                            .onTapGesture { quickActions = false }
                            .accessibilityHidden(true)
                        QuickMenu(location: .workspace) { quickActions = false }
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.branchyLine))
                            .shadow(color: .black.opacity(0.22), radius: 20, y: 10)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .padding(.top, 32)
                            .onExitCommand { quickActions = false }
                    }
                }
                .environmentObject(library)
                .branchyChrome()
                .preferredColorScheme(appearance == 0 ? nil : appearance == 1 ? .light : .dark)
                .task { library.start() }
                .task(id: interval) {
                    guard interval > 0 else { return }
                    while !Task.isCancelled {
                        do { try await Task.sleep(for: .seconds(interval)) } catch { break }
                        library.refresh(force: false, all: true)
                    }
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    library.refresh(force: false)
                }
                .onDisappear {
                    quickActions = false
                    library.blockingDialog = false
                    library.sheet = nil
                }
                .ignoresSafeArea(.container, edges: .top)
        } defaultValue: {
            .main
        }
        .defaultSize(width: 1390, height: 845)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…", action: updates.check).disabled(!updates.canCheck)
            }
            CommandGroup(replacing: .newItem) {
                Button("Show Branchy") { openWindow(value: WorkspaceSession.main) }
                Group {
                    Button("Open Repository…") {
                        openWindow(value: WorkspaceSession.main)
                        library.chooseFolder()
                    }.keyboardShortcut("o")
                    Button("New Repository…") { present(.initialize) }.keyboardShortcut("n")
                    Button("Clone Repository…") { present(.clone) }.keyboardShortcut(
                        "n", modifiers: [.command, .shift])
                    Button("Scan for Repositories…") { present(.discover) }
                    if let current = library.current {
                        Button("Forget Repository in Branchy") { library.forget(current) }
                            .disabled(library.working || library.loading)
                    }
                }.disabled(library.blockingDialog)
            }
            CommandMenu("Repository") {
                Group {
                    Button("Show Quick Actions") {
                        openWindow(value: WorkspaceSession.main)
                        if !library.blockingDialog { quickActions.toggle() }
                    }
                    .keyboardShortcut("k", modifiers: [.command, .option])
                    Button("Jump to Worktree…") { present(.jump) }.keyboardShortcut("k")
                    Button("Refresh") {
                        openWindow(value: WorkspaceSession.main)
                        library.refresh()
                    }.keyboardShortcut("r")
                    Divider()
                    ForEach(Array(WorkspacePage.allCases.enumerated()), id: \.element.id) { index, item in
                        Button(item.rawValue) {
                            openWindow(value: WorkspaceSession.main)
                            library.page = item
                        }.keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                    }
                    Divider()
                    if let tree = library.tree, tree.ready {
                        Button("Create Branch…") {
                            openWindow(value: WorkspaceSession.main)
                            library.present(.branch, tree)
                        }.keyboardShortcut(
                            "b", modifiers: [.command, .shift])
                        Button("New Worktree…") {
                            openWindow(value: WorkspaceSession.main)
                            library.present(.worktree, tree)
                        }.keyboardShortcut(
                            "t", modifiers: [.command, .shift])
                        if let repo = library.current {
                            Button("Fetch") { library.perform(RepoAction(.fetch, tree)) }
                                .keyboardShortcut("f", modifiers: [.command, .shift]).disabled(
                                    repo.remotes.isEmpty || library.working)
                            Button("Pull") { library.pull(repo, into: tree) }
                                .disabled(!repo.tracks(tree) || library.working)
                            Button(repo.tracks(tree) ? "Push" : "Publish Branch") {
                                openWindow(value: WorkspaceSession.main)
                                library.push(repo, from: tree)
                            }.disabled(tree.detached || repo.remotes.isEmpty || library.working)
                        }
                    }
                }.disabled(library.blockingDialog)
            }
        }
        MenuBarExtra(isInserted: $showMenu) {
            StatusMenu()
                .environmentObject(library)
                .branchyChrome()
                .preferredColorScheme(appearance == 0 ? nil : appearance == 1 ? .light : .dark)
        } label: {
            Image(nsImage: Self.mark).renderingMode(.template).accessibilityLabel("Branchy")
        }
        .menuBarExtraStyle(.window)

        Settings {
            Preferences().environmentObject(library).environmentObject(updates).branchyChrome()
                .preferredColorScheme(appearance == 0 ? nil : appearance == 1 ? .light : .dark)
        }
    }

    private func present(_ sheet: Presentation) {
        openWindow(value: WorkspaceSession.main)
        library.sheet = sheet
    }

    static let mark: NSImage = {
        guard let url = Bundle.main.url(forResource: "branchy-menu", withExtension: "svg"),
            let image = NSImage(contentsOf: url)
        else {
            return NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: "Branchy") ?? NSImage()
        }
        image.size = NSSize(width: 19, height: 19)
        image.isTemplate = true
        return image
    }()
}
