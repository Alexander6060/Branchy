import SwiftUI

struct BrandMark: View {
    var size: CGFloat = 26
    var inverted = false
    var body: some View {
        Image(nsImage: BranchyApp.mark).renderingMode(.template).resizable().scaledToFit()
            .frame(width: size, height: size)
            .foregroundStyle(inverted ? Color.branchyMint : .branchyAccent)
            .accessibilityHidden(true)
    }
}

struct BranchyButton: ButtonStyle {
    enum Mode { case primary, secondary, plain, destructive }
    private let mode: Mode
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.controlSize) private var size
    @State private var hovering = false

    init(_ mode: Mode = .secondary) { self.mode = mode }

    private var fill: Color {
        switch mode {
        case .primary: .branchyAccent
        case .destructive: Color.branchyDanger.opacity(0.1)
        case .plain: .clear
        case .secondary: Color.primary.opacity(scheme == .dark ? 0.095 : 0.054)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let height: CGFloat = size == .large ? 38 : size == .small ? 25 : 30
        let ink: Color =
            mode == .primary
            ? (scheme == .dark ? .branchyInk : .white) : (mode == .destructive ? .branchyDanger : .primary)
        let overlay = enabled ? (configuration.isPressed ? 0.15 : hovering ? 0.075 : 0) : 0
        configuration.label
            .font(
                .system(
                    size: size == .large ? 14 : size == .small ? 12 : 13, weight: mode == .primary ? .semibold : .medium
                )
            )
            .lineLimit(1)
            .foregroundStyle(ink)
            .padding(.horizontal, mode == .plain ? 7 : size == .large ? 16 : 11)
            .frame(minWidth: height, minHeight: height)
            .background(fill, in: RoundedRectangle(cornerRadius: 7))
            .background(Color.primary.opacity(overlay), in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                if mode == .primary {
                    RoundedRectangle(cornerRadius: 7).fill(ink.opacity(overlay)).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .opacity(enabled ? 1 : 0.45)
            .onHover { hovering = $0 }
    }
}

struct BranchySearch: View {
    let placeholder: String
    let findShortcut: Bool
    let autoFocus: Bool
    @Binding var text: String
    @FocusState private var focused: Bool

    init(_ placeholder: String, text: Binding<String>, findShortcut: Bool = false, autoFocus: Bool = false) {
        self.findShortcut = findShortcut
        self.autoFocus = autoFocus
        self.placeholder = placeholder
        _text = text
    }

    var body: some View {
        HStack(spacing: 8) {
            if findShortcut {
                Button {
                    focused = true
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .keyboardShortcut("f").buttonStyle(.plain)
                .accessibilityLabel("Find").help("Find (⌘F)")
            } else {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.branchyDetail)
            }
            TextField("", text: $text)
                .textFieldStyle(.plain).focused($focused).accessibilityLabel(placeholder)
                .overlay(alignment: .leading) {
                    if text.isEmpty {
                        Text(placeholder).lineLimit(1).foregroundStyle(Color.branchyDetail).allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            if !text.isEmpty {
                Button {
                    text = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.buttonStyle(.plain).accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 10).frame(height: 32)
        .background(Color.branchyCanvas, in: RoundedRectangle(cornerRadius: 7))
        .overlay(
            RoundedRectangle(cornerRadius: 7).strokeBorder(
                focused ? Color.branchyAccent : .branchyLine, lineWidth: focused ? 1.5 : 1)
        )
        .contentShape(Rectangle()).onTapGesture { focused = true }
        .task {
            guard autoFocus else { return }
            await Task.yield()
            if !Task.isCancelled { focused = true }
        }
    }
}

struct BranchyField: TextFieldStyle {
    func _body(configuration: TextField<Self._Label>) -> some View {
        configuration.textFieldStyle(.plain)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Color.branchyCanvas, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.branchyLine))
    }
}

struct HoverRow: ViewModifier {
    @State private var hover = false
    var selected = false
    func body(content: Content) -> some View {
        content
            .background(
                selected ? Color.branchyAccent.opacity(0.12) : .primary.opacity(hover ? 0.05 : 0),
                in: RoundedRectangle(cornerRadius: 7)
            )
            .onHover { hover = $0 }
    }
}

struct BranchyOptions<Option: Hashable>: View {
    let items: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    var body: some View {
        HStack(spacing: 3) {
            ForEach(items, id: \.self) { item in
                let selected = item == selection
                Button {
                    selection = item
                } label: {
                    Text(title(item)).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(selected ? Color.branchyAccent : .branchyDetail)
                        .padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
                }.buttonStyle(.plain)
                    .modifier(HoverRow(selected: selected))
                    .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.fixedSize()
    }
}

// Native List paints a second system selection behind custom rows.
struct BranchySelectionList<ID: Hashable, Rows: View>: View {
    let ids: [ID]
    @Binding var selection: ID?
    @ViewBuilder let rows: () -> Rows
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2, pinnedViews: .sectionHeaders, content: rows)
                    .padding(.horizontal, 8).padding(.vertical, 4)
            }
            .focusable().focusEffectDisabled()
            .onMoveCommand { direction in
                guard !ids.isEmpty, direction == .up || direction == .down else { return }
                let index = selection.flatMap { ids.firstIndex(of: $0) } ?? -1
                let target = ids[max(0, min(ids.count - 1, index + (direction == .down ? 1 : -1)))]
                selection = target
            }
            .onChange(of: selection, initial: true) { if let selection { scroll.scrollTo(selection) } }
        }
    }
}

extension View {
    // A single-line text field normally consumes the arrow keys for caret movement.
    func navigateResults(_ navigate: @escaping (Int) -> Void) -> some View {
        onKeyPress(keys: [.upArrow, .downArrow]) { key in
            guard key.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return .ignored }
            navigate(key.key == .downArrow ? 1 : -1)
            return .handled
        }
    }
}
