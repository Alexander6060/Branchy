import SwiftUI

struct ExclusionList: View {
    @EnvironmentObject var library: Library
    var body: some View {
        Section("Excluded folders") {
            ForEach(library.exclusions, id: \.self) { folder in
                HStack {
                    Text(folder).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button {
                        library.exclusions.removeAll { $0 == folder }
                    } label: {
                        Image(systemName: "minus.circle")
                    }.buttonStyle(BranchyButton(.plain)).accessibilityLabel("Include \(folder)")
                }
            }
            Button("Exclude Folder…") {
                if let url = folderPanel(prompt: "Exclude"), !library.exclusions.contains(url.path) {
                    library.exclusions.append(url.path)
                }
            }
        }
    }
}

func folderPanel(prompt: String) -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = prompt
    return panel.runModal() == .OK ? panel.url?.resolvingSymlinksInPath() : nil
}

struct CreateRepository: View {
    let cloning: Bool
    @EnvironmentObject var library: Library
    @Environment(\.closeBranchyDialog) var dismiss
    @State private var source = ""
    @State private var folder = ""
    @State private var name = ""
    @State private var error: String?
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(cloning ? "Clone repository" : "New repository").font(.title2.bold())
            if cloning {
                TextField("HTTPS, SSH or local path", text: $source)
                    .onChange(of: source) {
                        name = URL(fileURLWithPath: source).deletingPathExtension().lastPathComponent
                    }
            }
            TextField("Repository folder name", text: $name)
            HStack {
                Text(folder.isEmpty ? "Choose a parent folder" : folder).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Choose…") { if let url = folderPanel(prompt: "Choose") { folder = url.path } }
            }
            if let error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(cloning ? "Clone" : "Create", action: create).buttonStyle(BranchyButton(.primary))
                    .keyboardShortcut(.defaultAction)
                    .disabled(
                        folder.isEmpty || name.isEmpty || name.contains("/") || name == "." || name == ".."
                            || (cloning && source.isEmpty))
            }
        }.padding(24).frame(width: 480).textFieldStyle(BranchyField()).disabled(busy).branchyDismissDisabled(busy)
    }

    private func create() {
        busy = true
        Task {
            defer { busy = false }
            do {
                let path = URL(fileURLWithPath: folder).appendingPathComponent(name).path
                guard !FileManager.default.fileExists(atPath: path) else {
                    throw BranchyError("This folder already exists.")
                }
                let args =
                    try cloning ? ["clone", "--", validatedRemote(source), path] : ["init", "-b", "main", "--", path]
                let directory = folder
                _ = try await GitActivity.shared.writing { try await Git.run(args, at: directory) }
                dismiss()
                library.add([path])
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct ReconnectView: View {
    @EnvironmentObject var library: Library
    @Environment(\.closeBranchyDialog) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review unavailable folders").font(.title2.bold())
            Text(
                "These folders were disconnected, excluded or replaced. Only reopen repositories you trust. Git configuration and hooks may run commands."
            )
            .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(library.missing, id: \.self) { path in
                        HStack {
                            Text(path).textSelection(.enabled)
                            Spacer()
                            Button("Forget") {
                                library.missing.removeAll { $0 == path }
                                library.save()
                                if library.missing.isEmpty { dismiss() }
                            }
                            Button("Trust and Open") {
                                dismiss()
                                library.add([path])
                            }.buttonStyle(BranchyButton(.primary))
                        }.padding(8).modifier(HoverRow())
                    }
                }
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.frame(width: 580, height: 315).padding(20)
    }
}
