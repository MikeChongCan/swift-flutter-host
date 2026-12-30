import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public enum LayoutDirectionBehavior: Equatable, Sendable {
    case fixed
    case mirrors(in: LayoutDirection)

    public static var mirrors: Self { .mirrors(in: .rightToLeft) }

    func shouldMirror(in direction: LayoutDirection) -> Bool { self == .mirrors(in: direction) }
}

private struct _LayoutDirectionEffect: ViewModifier {
    @Environment(\.layoutDirection) private var direction
    let behavior: LayoutDirectionBehavior

    func body(content: Content) -> some View {
        content.scaleEffect(x: behavior.shouldMirror(in: direction) ? -1 : 1)
    }
}

extension View {
    public func layoutDirectionBehavior(_ behavior: LayoutDirectionBehavior) -> some View {
        modifier(_LayoutDirectionEffect(behavior: behavior))
    }
}

extension Shape {
    public var layoutDirectionBehavior: LayoutDirectionBehavior { .mirrors }

    func path(in rect: CGRect, layoutDirection direction: LayoutDirection) -> Path {
        let original = path(in: rect)
        guard layoutDirectionBehavior.shouldMirror(in: direction) else { return original }
        return original.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.midX * 2, ty: 0))
    }
}
