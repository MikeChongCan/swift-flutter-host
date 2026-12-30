/// The title and icon presentation of controls in a window toolbar.
public struct ToolbarLabelStyle: RawRepresentable, Equatable, Sendable {
    private enum Value: String, Sendable { case automatic, iconOnly, titleAndIcon, titleOnly }
    private let value: Value

    private init(_ value: Value) { self.value = value }

    public init?(rawValue: String) {
        guard let value = Value(rawValue: rawValue) else { return nil }
        self.value = value
    }

    public var rawValue: String { value.rawValue }
    public static let automatic = Self(.automatic)
    public static let iconOnly = Self(.iconOnly)
    public static let titleAndIcon = Self(.titleAndIcon)
    public static let titleOnly = Self(.titleOnly)

    var showsTitle: Bool { value == .titleAndIcon || value == .titleOnly }
}

enum WindowToolbarLabelSource {
    case fixed(ToolbarLabelStyle)
    case selection(Binding<ToolbarLabelStyle>)

    var binding: Binding<ToolbarLabelStyle>? {
        if case .selection(let binding) = self { return binding }
        return nil
    }

    @MainActor var style: ToolbarLabelStyle {
        switch self {
        case .fixed(let style): style
        case .selection(let binding): binding.wrappedValue
        }
    }
}

private enum WindowToolbarLabelSourceKey: EnvironmentKey {
    static var defaultValue: WindowToolbarLabelSource? { nil }
}

private enum ActiveToolbarLabelStyleKey: EnvironmentKey {
    static let defaultValue: ToolbarLabelStyle? = nil
}

extension EnvironmentValues {
    var windowToolbarLabelSource: WindowToolbarLabelSource? {
        get { self[WindowToolbarLabelSourceKey.self] }
        set { self[WindowToolbarLabelSourceKey.self] = newValue }
    }

    public internal(set) var toolbarLabelStyle: ToolbarLabelStyle? {
        get { self[ActiveToolbarLabelStyleKey.self] }
        set { self[ActiveToolbarLabelStyleKey.self] = newValue }
    }
}

extension Scene {
    public func windowToolbarLabelStyle(fixed style: ToolbarLabelStyle) -> some Scene {
        environment(\.windowToolbarLabelSource, .fixed(style))
    }

    public func windowToolbarLabelStyle(_ style: Binding<ToolbarLabelStyle>) -> some Scene {
        environment(\.windowToolbarLabelSource, .selection(style))
    }
}

struct ToolbarItemLabelAppearance: ViewModifier {
    let style: ToolbarLabelStyle?
    var automatic: ToolbarLabelStyle? = nil

    func body(content: Content) -> some View {
        let resolved = style == nil || style == .automatic ? automatic : style
        return content.transformEnvironment(\.labelStyleBox) { box in
            guard let resolved else { return }
            switch resolved {
            case .iconOnly: box = Self.erase(IconOnlyLabelStyle())
            case .titleOnly: box = Self.erase(TitleOnlyLabelStyle())
            case .titleAndIcon: box = Self.erase(TitleAndIconLabelStyle())
            default: break
            }
        }
    }

    private static func erase<S: LabelStyle>(_ style: S) -> AnyLabelStyleBox {
        AnyLabelStyleBox(make: { AnyView(style.makeBody(configuration: $0)) }, identity: ObjectIdentifier(S.self), style: style)
    }
}
