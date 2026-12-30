import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct BorderedTextFieldStyle: TextFieldStyle { public init() {} }
extension TextFieldStyle where Self == BorderedTextFieldStyle {
    public static var bordered: Self { Self() }
}

public struct GroupedListStyle: ListStyle { public init() {} }
extension ListStyle where Self == GroupedListStyle {
    public static var grouped: Self { Self() }
}

public struct TabsPickerStyle: PickerStyle { public init() {} }
extension PickerStyle where Self == TabsPickerStyle {
    public static var tabs: Self { Self() }
}

public struct GlassButtonStyle: PrimitiveButtonStyle {
    let glass: Glass
    public init() { glass = .regular }
    public init(_ glass: Glass) { self.glass = glass }

    public func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) { configuration.label }
            .buttonStyle(GlassButtonSurface(glass: glass, prominent: false))
    }
}

public struct GlassProminentButtonStyle: PrimitiveButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) { configuration.label }
            .buttonStyle(GlassButtonSurface(glass: .regular, prominent: true))
    }
}

extension PrimitiveButtonStyle where Self == GlassButtonStyle {
    public static var glass: Self { Self() }
    public static func glass(_ glass: Glass) -> Self { Self(glass) }
}

extension PrimitiveButtonStyle where Self == GlassProminentButtonStyle {
    public static var glassProminent: Self { Self() }
}

private struct GlassButtonSurface: ButtonStyle {
    let glass: Glass
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        Surface(label: configuration.label, glass: glass, prominent: prominent, pressed: configuration.isPressed,
                destructive: configuration.role == .destructive)
    }

    private struct Surface: View {
        let label: ButtonStyleConfiguration.Label
        let glass: Glass
        let prominent: Bool
        let pressed: Bool
        let destructive: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size

        var body: some View {
            let height: CGFloat = switch size {
            case .mini: 24
            case .small: 30
            case .large, .extraLarge: 48
            default: 40
            }
            let accent = destructive ? Color.red : Color.accentColor
            label
                .foregroundStyle(prominent ? Color.white : destructive ? .red : .primary)
                .padding(.horizontal, 16)
                .frame(minHeight: height)
                // A translucent glass tint alone leaves a white label nearly
                // invisible over a light backdrop. Keep a saturated color
                // layer behind the label and let the glass show through.
                .background {
                    if prominent { Capsule().fill(accent.opacity(0.88)) }
                }
                .glassEffect(glass.interactive(enabled), in: Capsule())
                .contentShape(Capsule())
                .opacity(enabled ? (pressed ? 0.76 : 1) : 0.5)
        }
    }
}

public struct TextEditorStyleConfiguration: View {
    public let content: _StyleContent
    init(content: some View) { self.content = _StyleContent(content) }
    public var body: some View { content }
}

public struct DatePickerStyleConfiguration {
    public struct Label: View {
        let content: _StyleContent
        public var body: some View { content }
    }

    public let label: Label
    public let displayedComponents: DatePickerComponents
    public let minimumDate: Date?
    public let maximumDate: Date?
    @Binding public var selection: Date

    @MainActor
    init(label: some View, components: DatePickerComponents, range: ClosedRange<Date>?, selection: Binding<Date>) {
        self.label = Label(content: _StyleContent(label))
        self.displayedComponents = components
        minimumDate = range?.lowerBound
        maximumDate = range?.upperBound
        _selection = selection
    }

    var range: ClosedRange<Date>? {
        if let minimumDate, let maximumDate { return minimumDate...maximumDate }
        return nil
    }
}

extension DatePickerStyleConfiguration.Label: _NamedLabel {
    var _name: String? { MenuItems.title(of: content).0 }
}

extension DatePickerStyleConfiguration.Label: _MenuLabelConvertible {
    var _menuLabel: (String, String?) { MenuItems.title(of: content) }
}
