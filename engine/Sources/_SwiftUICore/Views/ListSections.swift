import Foundation

enum ListSectionMarginsTraitKey: _ViewTraitKey {
    static let defaultValue = _PartialEdgeInsets()
}

enum ListSectionIndexLabelTraitKey: _ViewTraitKey {
    static var defaultValue: Text? { nil }
}

enum ListSectionIndexVisibilityKey: EnvironmentKey {
    static let defaultValue = Visibility.automatic
}

extension EnvironmentValues {
    var listSectionIndexVisibility: Visibility {
        get { self[ListSectionIndexVisibilityKey.self] }
        set { self[ListSectionIndexVisibilityKey.self] = newValue }
    }
}

extension View {
    public func listSectionMargins(_ edges: Edge.Set = .all, _ length: CGFloat?) -> some View {
        _transformTrait(ListSectionMarginsTraitKey.self) { margins in
            if edges.contains(.top) { margins.top = length }
            if edges.contains(.bottom) { margins.bottom = length }
            if edges.contains(.leading) { margins.leading = length }
            if edges.contains(.trailing) { margins.trailing = length }
        }
    }

    public func sectionIndexLabel(_ label: Text?) -> some View {
        modifier(_TraitWritingModifier<ListSectionIndexLabelTraitKey>(value: label))
    }

    public func sectionIndexLabel(_ label: LocalizedStringKey) -> some View { sectionIndexLabel(Text(label)) }

    @_disfavoredOverload public func sectionIndexLabel<S: StringProtocol>(_ label: S) -> some View {
        sectionIndexLabel(Text(label))
    }

    public func listSectionIndexVisibility(_ visibility: Visibility) -> some View {
        environment(\.listSectionIndexVisibility, visibility)
    }
}

struct ListSectionIndexTarget: Hashable {
    let row: ViewListID
}

struct ListSectionIndexEntry: Equatable, Identifiable {
    let id: ListSectionIndexTarget
    let label: Text
    let jump: @MainActor () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id && lhs.label == rhs.label }
}

enum ListSectionIndexKey: PreferenceKey {
    static var defaultValue: [ListSectionIndexEntry] { [] }
    static func reduce(value: inout [ListSectionIndexEntry], nextValue: () -> [ListSectionIndexEntry]) {
        value.append(contentsOf: nextValue())
    }
}

struct ListSectionIndexRail: View {
    let entries: [ListSectionIndexEntry]
    @Environment(\.tint) private var tint
    @GestureState private var dragging = false
    @State private var lastJump: ListSectionIndexTarget?

    var body: some View {
        GeometryReader { proxy in
            let height = min(21, max(1, proxy.size.height / CGFloat(max(1, entries.count))))
            VStack(spacing: 0) {
                ForEach(entries) { entry in
                    Button(action: entry.jump) {
                        entry.label
                            .font(.system(size: min(13, height), weight: .semibold))
                            .lineLimit(1)
                            .frame(width: 28, height: height)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Jump to \(entry.label.plainString)"))
                }
            }
            .foregroundStyle(tint ?? Color.accentColor)
            .background {
                if dragging { Capsule().fill(Color.controlBackground.opacity(0.88)) }
            }
            .contentShape(Rectangle())
            .simultaneousGesture(DragGesture(minimumDistance: 3)
                .updating($dragging) { _, flag, _ in flag = true }
                .onChanged { value in
                    guard !entries.isEmpty else { return }
                    let row = min(entries.count - 1, max(0, Int(value.location.y / height)))
                    let target = entries[row]
                    if target.id != lastJump { lastJump = target.id; target.jump() }
                }
                .onEnded { _ in lastJump = nil })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 32)
    }
}
