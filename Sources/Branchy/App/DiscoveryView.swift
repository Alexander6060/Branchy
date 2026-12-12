import SwiftUI

struct DiscoveryView: View {
    @EnvironmentObject private var library: Library
    @Environment(\.closeBranchyDialog) private var dismiss
    @State private var roots = Discovery.localDisks
    @State private var thorough = false
    @State private var progress = Discovery.Progress()
    @State private var selected = Set<String>()
    @State private var job: Task<Void, Never>?
    @State private var started = false
    @State private var stopped = false
    @State private var showSkipped = false
    @State private var filter = ""
    @State private var generation = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "viewfinder").font(.title).foregroundStyle(Color.branchyAccent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 20, weight: .bold)).tracking(-0.25)
                    Text(subtitle).font(.callout).foregroundStyle(Color.branchyDetail)
                }
                Spacer()
                if job != nil { ProgressView().controlSize(.small) }
            }.padding(21)
            Divider()
            if started { results } else { configuration }
            Divider()
            HStack {
                if started {
                    if job != nil {
                        Button("Stop Scan") {
                            stopped = true
                            job?.cancel()
                        }.disabled(stopped)
                    } else {
                        Button("Change Locations") {
                            started = false
                            selected.removeAll()
                        }
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if started {
                    Button(selected.isEmpty ? "Trust and Add" : "Trust and Add \(selected.count)") {
                        let paths = projects.filter { selected.contains($0.id) && !$0.known }.map(\.path)
                        job?.cancel()
                        dismiss()
                        library.add(paths)
                    }.disabled(selected.isEmpty).buttonStyle(BranchyButton(.primary))
                } else {
                    Button("Start Scan", action: scan).disabled(roots.isEmpty)
                        .keyboardShortcut(.defaultAction).buttonStyle(BranchyButton(.primary))
                }
            }.padding(16).background(Color.branchyPanel)
        }.buttonStyle(BranchyButton()).frame(width: 640, height: 518)
            .background(Color.branchyCanvas).onDisappear { job?.cancel() }
    }

    private var title: String {
        if !started { return "Find repositories" }
        if stopped { return "Scan stopped" }
        return job == nil ? "Review repositories" : "Looking for Git repositories"
    }

    private var subtitle: String {
        if !started { return "Branchy reads local Git metadata. No network access is needed." }
        return "\(progress.count.formatted()) folders checked  ·  \(progress.found.count.formatted()) Git folders"
    }

    private var configuration: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Scan locations").font(.headline)
                    Spacer()
                    Button("All Local Disks") { roots = Discovery.localDisks }
                    Button("Choose Folder…") {
                        if let url = folderPanel(prompt: "Scan Here") {
                            roots = roots.filter { !Discovery.localDisks.contains($0) && $0 != url.path } + [url.path]
                        }
                    }
                }
                ForEach(roots, id: \.self) { root in
                    HStack {
                        Label(
                            root == "/" ? "Startup disk" : root, systemImage: root == "/" ? "internaldrive" : "folder"
                        )
                        .lineLimit(1).truncationMode(.middle).help(root)
                        Spacer()
                        Button {
                            roots.removeAll { $0 == root }
                        } label: {
                            Image(systemName: "xmark")
                        }
                        .buttonStyle(BranchyButton(.plain)).accessibilityLabel("Remove \(root)")
                    }.padding(.horizontal, 10).padding(.vertical, 5).background(
                        Color.branchyPanel, in: RoundedRectangle(cornerRadius: 7))
                }
                if roots.isEmpty { Text("Choose a folder or restore all local disks.").foregroundStyle(.secondary) }
                Toggle("Include dependencies, caches and build folders", isOn: $thorough)
                Text(
                    thorough
                        ? "A deeper search may take longer. Network mounts and cloud placeholders are still skipped."
                        : "Quick scan prioritizes your projects and skips generated folders, app bundles and system libraries."
                )
                .font(.callout).foregroundStyle(Color.branchyDetail).fixedSize(horizontal: false, vertical: true)
                Divider()
                ExclusionList()
                Text(
                    "macOS may ask for folder access. You can review results and add projects while the scan continues."
                )
                .font(.callout).foregroundStyle(Color.branchyDetail).fixedSize(horizontal: false, vertical: true)
            }.padding(21).frame(maxWidth: .infinity, alignment: .leading)
        }.controlSize(.small)
    }

    private var projects: [DiscoveredProject] {
        DiscoveredProject.group(progress, known: Set(library.repositories.map(\.id)))
    }

    private var results: some View {
        let all = projects
        let visible = all.filter { $0.matches(filter) }
        let skipped = progress.skipped.filter { filter.isEmpty || $0.localizedCaseInsensitiveContains(filter) }
        return VStack(spacing: 10) {
            HStack {
                BranchySearch("Filter name or path", text: $filter)
                BranchyOptions(items: [false, true], selection: $showSkipped) { skipped in
                    skipped ? "Skipped \(progress.skipped.count)" : "Projects \(all.count)"
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if showSkipped {
                        ForEach(skipped, id: \.self) { path in
                            Text(path).font(.callout).textSelection(.enabled).padding(.vertical, 5)
                        }
                    } else {
                        ForEach(visible) { item in
                            Toggle(
                                isOn: Binding(
                                    get: { selected.contains(item.id) || item.known },
                                    set: { value in
                                        if value { selected.insert(item.id) } else { selected.remove(item.id) }
                                    })
                            ) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name).fontWeight(.medium)
                                        Text((item.path as NSString).abbreviatingWithTildeInPath)
                                            .font(.caption).foregroundStyle(Color.branchyDetail).truncationMode(.middle)
                                    }.lineLimit(1)
                                    Spacer()
                                    if item.known {
                                        Text("Already open").foregroundStyle(.secondary)
                                    } else if item.paths.count > 1 {
                                        Text("\(item.paths.count) worktrees").foregroundStyle(.secondary)
                                    }
                                }.contentShape(Rectangle())
                            }.disabled(item.known).help(item.paths.joined(separator: "\n"))
                                .padding(.horizontal, 8).padding(.vertical, 6).modifier(
                                    HoverRow(selected: selected.contains(item.id)))
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.overlay {
                if showSkipped ? skipped.isEmpty : visible.isEmpty {
                    Text(
                        job != nil
                            ? "Searching…"
                            : !filter.isEmpty
                                ? "No matches"
                                : showSkipped
                                    ? "No inaccessible folders"
                                    : "No projects found. Try a different folder or a deeper scan."
                    )
                    .foregroundStyle(Color.branchyDetail)
                }
            }
            HStack {
                if !showSkipped {
                    Button("Select Visible") { selected.formUnion(visible.filter { !$0.known }.map(\.id)) }
                    Button("Clear") { selected.removeAll() }.disabled(selected.isEmpty)
                }
                Spacer()
                Text(progress.folder).lineLimit(1).truncationMode(.middle).font(.caption).foregroundStyle(
                    Color.branchyDetail)
            }.controlSize(.small).frame(height: 26)
            Text(
                "Only add repositories you trust. Git hooks and settings can run commands. Linked worktrees will be grouped automatically."
            )
            .foregroundStyle(Color.branchyDetail).font(.callout).fixedSize(horizontal: false, vertical: true)
        }.padding(.horizontal, 20).padding(.vertical, 13)
    }

    private func scan() {
        started = true
        stopped = false
        showSkipped = false
        filter = ""
        progress = .init()
        generation += 1
        let ticket = generation
        job = Task {
            let result = await Discovery.scan(roots: roots, excluding: library.exclusions, thorough: thorough) {
                update in
                Task { @MainActor in
                    if ticket == generation, job != nil, !stopped, update.count >= progress.count { progress = update }
                }
            }
            guard ticket == generation else { return }
            progress = result
            job = nil
        }
    }
}

struct DiscoveredProject: Identifiable {
    let id: String
    let path: String
    let paths: [String]
    let known: Bool
    var name: String { URL(fileURLWithPath: path).lastPathComponent }

    func matches(_ query: String) -> Bool {
        query.isEmpty || paths.contains { $0.localizedCaseInsensitiveContains(query) }
    }

    static func group(_ progress: Discovery.Progress, known: Set<String>) -> [Self] {
        var groups = [String: [String]]()
        var order = [String]()
        for path in progress.found {
            let common = progress.commonDirectories[path] ?? path
            if groups[common] == nil { order.append(common) }
            groups[common, default: []].append(path)
        }
        return order.compactMap { id in
            guard let paths = groups[id], let first = paths.first else { return nil }
            let main = paths.first { $0 + "/.git" == id || $0 == id }
            return Self(id: id, path: main ?? first, paths: paths, known: known.contains(id))
        }
    }
}
