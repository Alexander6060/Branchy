import SwiftUI

struct BranchyEmpty: View {
    let title: String
    let systemImage: String
    let description: String?

    init(_ title: String, systemImage: String, description: String? = nil) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
    }

    var body: some View {
        VStack(spacing: 9) {
            Image(systemName: systemImage).font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color.branchyAccent).padding(.bottom, 3)
            Text(title).font(.system(size: 16, weight: .semibold))
            if let description {
                Text(description).font(.callout).foregroundStyle(Color.branchyDetail)
                    .textSelection(.enabled).frame(maxWidth: 355)
            }
        }.multilineTextAlignment(.center).padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct BranchyToggle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    var trailing = false
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 8) {
                if trailing {
                    configuration.label
                    Spacer()
                }
                Capsule()
                    .fill(configuration.isOn ? Color.branchyAccent : Color.branchyDetail.opacity(0.56))
                    .frame(width: 29, height: 17)
                    .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                        Circle().fill(.white).frame(width: 13, height: 13).padding(2)
                    }
                if !trailing { configuration.label }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).opacity(enabled ? 1 : 0.5)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
    }
}

private struct BranchyProgress: ProgressViewStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            TimelineView(.animation(minimumInterval: 1.0 / 12, paused: reduceMotion)) { context in
                let tick = Int(context.date.timeIntervalSinceReferenceDate * 12)
                HStack(alignment: .center, spacing: 2) {
                    ForEach(0..<3) { offset in
                        Capsule().fill(Color.branchyAccent)
                            .frame(width: 3, height: [5, 9, 14, 9, 5, 5][(tick + offset) % 6])
                    }
                }.frame(height: 15)
            }
            configuration.label?.font(.callout).foregroundStyle(Color.branchyDetail)
        }
    }
}

extension View {
    func branchyChrome() -> some View {
        self.buttonStyle(BranchyButton()).toggleStyle(BranchyToggle())
            .textFieldStyle(BranchyField()).progressViewStyle(BranchyProgress()).tint(.branchyAccent)
    }
}
