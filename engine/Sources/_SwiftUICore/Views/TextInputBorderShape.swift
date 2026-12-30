import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The contour of a text input control or of a shape drawn to match it.
public struct TextInputBorderShape: InsettableShape, Equatable, Sendable {
    private enum Kind: Equatable, Sendable { case automatic, capsule, roundedRectangle, environment }
    private let kind: Kind
    private let insetAmount: CGFloat

    private nonisolated init(_ kind: Kind, inset: CGFloat = 0) {
        self.kind = kind
        insetAmount = inset
    }

    public nonisolated static var automatic: Self { Self(.automatic) }
    public nonisolated static var capsule: Self { Self(.capsule) }
    public nonisolated static var roundedRectangle: Self { Self(.roundedRectangle) }
    fileprivate nonisolated static var environment: Self { Self(.environment) }

    public var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

    public func inset(by amount: CGFloat) -> some InsettableShape { Self(kind, inset: insetAmount + amount) }

    public func path(in rect: CGRect) -> Path {
        guard !rect.isEmpty, !rect.isInfinite, insetAmount.isFinite,
              insetAmount * 2 < min(rect.width, rect.height) else { return Path() }
        let selected = kind == .environment ? Self.ambientPreference : self
        let radius = selected.kind == .capsule ? min(rect.width, rect.height) / 2 : 6
        let adjusted = max(0, radius - insetAmount)
        var path = Path()
        path.addRoundedRect(in: rect.insetBy(dx: insetAmount, dy: insetAmount),
                            cornerSize: CGSize(width: adjusted, height: adjusted))
        return path
    }

    /// The input or search control resolves the platform default when there is no explicit contour.
    var explicit: Self? { kind == .capsule || kind == .roundedRectangle ? self : nil }

    @MainActor private static var renderEnvironment: Attribute<EnvironmentValues>?

    @MainActor
    private static var ambientPreference: Self {
        let environment = renderEnvironment?.value ?? EnvironmentValues.ambient
        let preference = environment?._textInputBorderShape.explicit
        return preference ?? .roundedRectangle
    }

    /// The environment is read only if a path actually contains the environment's border shape.
    @MainActor
    static func withEnvironment<R>(_ environment: Attribute<EnvironmentValues>, _ body: @MainActor () -> R) -> R {
        let previous = renderEnvironment
        renderEnvironment = environment
        defer { renderEnvironment = previous }
        return body()
    }
}

extension Shape where Self == TextInputBorderShape {
    public nonisolated static var textInputBorder: TextInputBorderShape { .environment }
}

private struct TextInputBorderShapeKey: EnvironmentKey {
    static let defaultValue = TextInputBorderShape.automatic
}

extension EnvironmentValues {
    var _textInputBorderShape: TextInputBorderShape {
        get { self[TextInputBorderShapeKey.self] }
        set { self[TextInputBorderShapeKey.self] = newValue }
    }
}

extension View {
    public func textInputBorderShape(_ shape: TextInputBorderShape) -> some View {
        environment(\._textInputBorderShape, shape)
    }
}

/// A change in the search border changes the path while keeping its focused editor mounted.
struct SearchInputClip: PlatformEffectModifier {
    static var hasActions: Bool { false }
    static var pathComponent: String { "searchInputClip" }
    let shape: TextInputBorderShape?

    func effect(size: CGSize) -> DisplayEffect {
        guard let shape else { return .group }
        return .clip(shape.path(in: CGRect(origin: .zero, size: size)))
    }
}

struct SearchInputHitShape: Shape {
    let border: TextInputBorderShape?

    func path(in rect: CGRect) -> Path { border?.path(in: rect) ?? Capsule().path(in: rect) }
}
