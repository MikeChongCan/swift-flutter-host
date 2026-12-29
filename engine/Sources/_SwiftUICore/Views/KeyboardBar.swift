import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

private struct KeyboardItemsKey: EnvironmentKey {
    static var defaultValue: [ToolbarEntry] { [] }
}

extension EnvironmentValues {
    var keyboardItems: [ToolbarEntry] {
        get { self[KeyboardItemsKey.self] }
        set { self[KeyboardItemsKey.self] = newValue }
    }
}

@MainActor
struct KeyboardTarget {
    let field: FocusRequest.Memory
    let environment: Attribute<EnvironmentValues>
}

extension _ViewInputs {
    func fieldFocusHandler(_ field: FocusRequest.Memory) -> @MainActor (Bool) -> Void {
        let update = focusHandler(field)
        guard let target = host.keyboardTarget else { return update }
        let environment = self.environment
        // A late blur or removal of the old field must not hide its successor's bar.
        func clear() {
            if let current = target.peekValue, current?.field === field { target.setValue(nil) }
        }
        subgraph.onDestroy { clear() }
        return { focused in
            if focused { target.setValue(KeyboardTarget(field: field, environment: environment)) }
            else { clear() }
            update(focused)
        }
    }
}

/// Mounted after presentations, outside scroll and keyboard-ignoring subtrees.
struct KeyboardBar: View {
    static let height: CGFloat = 48
    let items: Attribute<[ToolbarEntry]>
    @Environment(\.layoutDirection) private var direction

    var body: some View {
        let entries = items.value
        if !entries.isEmpty {
            HStack(spacing: 8) {
                ForEach(direction == .rightToLeft ? Array(entries.reversed()) : entries, id: \.id) { entry in
                    entry.content
                        .buttonStyle(KeyboardButtonStyle())
                        .environment(\.self, entry.environment)
                        ._accessibility { properties in
                            if properties.label == nil { properties.label = entry.button?.title ?? entry.button?.help }
                            if entry.button != nil { properties.addedTraits.insert(.isButton) }
                        }
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: Self.height)
        }
    }
}

private struct KeyboardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 17, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(configuration.role == .destructive ? Color.red : Color.primary)
            .padding(.horizontal, 16)
            .frame(minWidth: 48, minHeight: KeyboardBar.height)
            .background { PhoneBarCapsule() }
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
