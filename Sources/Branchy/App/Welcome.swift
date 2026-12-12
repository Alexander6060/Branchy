import SwiftUI

struct Welcome: View {
    @EnvironmentObject private var library: Library
    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                Color.branchyInk
                VStack(spacing: 25) {
                    HStack(spacing: 10) {
                        BrandMark(size: 42, inverted: true)
                        Text("Branchy").font(.system(size: 38, weight: .bold, design: .rounded)).tracking(-1)
                    }.foregroundStyle(.white)
                    BranchDiagram().frame(height: 120)
                }.padding(.bottom, 20)
            }.containerRelativeFrame(.horizontal) { length, _ in length * 0.41 }
            VStack(alignment: .leading, spacing: 0) {
                if library.loading {
                    ProgressView("Opening your repositories…")
                } else {
                    Text("Open a repository").font(.system(size: 28, weight: .bold)).tracking(-0.6)
                    Text("Find Git projects on this Mac or open a folder. Linked worktrees appear together.")
                        .foregroundStyle(Color.branchyDetail).font(.system(size: 14)).lineSpacing(3).padding(.top, 9)
                    HStack(spacing: 10) {
                        Button {
                            library.sheet = .discover
                        } label: {
                            Label("Scan This Mac", systemImage: "viewfinder")
                        }.buttonStyle(BranchyButton(.primary)).keyboardShortcut(.defaultAction)
                        Button {
                            library.chooseFolder()
                        } label: {
                            Label("Open Folder…", systemImage: "folder")
                        }.buttonStyle(BranchyButton())
                    }.controlSize(.large).padding(.vertical, 26)
                    Divider()
                    option("Clone a repository", "arrow.down.to.line", "⇧⌘N") { library.sheet = .clone }
                    Divider()
                    option("Create a repository", "plus", "⌘N") { library.sheet = .initialize }
                    if !library.missing.isEmpty {
                        Divider()
                        option(
                            "Review unavailable folders (\(library.missing.count))",
                            "externaldrive.badge.exclamationmark", ""
                        ) {
                            library.sheet = .reconnect
                        }
                    }
                }
            }.frame(maxWidth: 396, alignment: .leading).padding(40)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.branchyCanvas)
    }

    private func option(_ name: String, _ symbol: String, _ shortcut: String, perform: @escaping () -> Void)
        -> some View
    {
        Button(action: perform) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Color.branchyAccent).frame(width: 20)
                Text(name).fontWeight(.medium)
                Spacer()
                Text(shortcut).font(.callout).foregroundStyle(Color.branchyDetail)
            }.padding(.horizontal, 8).frame(height: 41).contentShape(Rectangle())
        }.buttonStyle(.plain).modifier(HoverRow()).padding(.vertical, 4)
    }
}

private struct BranchDiagram: View {
    var body: some View {
        Canvas { context, size in
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * size.width, y: y) }
            func lane(_ start: CGFloat, _ end: CGFloat, _ y: CGFloat, _ color: Color, _ stops: [CGFloat]) {
                let wing = min(0.14, (end - start) / 2)
                var line = Path()
                line.move(to: point(start, 60))
                line.addCurve(
                    to: point(start + wing, y), control1: point(start + wing * 0.5, 60),
                    control2: point(start + wing * 0.5, y))
                line.addLine(to: point(end - wing, y))
                line.addCurve(
                    to: point(end, 60), control1: point(end - wing * 0.5, y), control2: point(end - wing * 0.5, 60))
                context.stroke(line, with: .color(color), lineWidth: 2)
                for x in stops {
                    let rect = CGRect(x: x * size.width - 5, y: y - 5, width: 10, height: 10)
                    context.fill(Path(ellipseIn: rect), with: .color(.branchyInk))
                    context.stroke(Path(ellipseIn: rect), with: .color(color), lineWidth: 2)
                }
            }
            lane(0.12, 0.68, 21, Color(red: 0.63, green: 0.68, blue: 1), [0.30, 0.47])
            lane(0.39, 0.88, 99, Color(red: 1, green: 0.73, blue: 0.4), [0.56, 0.71])
            lane(0, 1, 60, .branchyMint, [0.12, 0.25, 0.39, 0.51, 0.68, 0.88])
        }.accessibilityHidden(true)
    }
}
