import Foundation

private struct HoverEnabledKey: EnvironmentKey { static let defaultValue = true }
private struct PreferredHoverKey: EnvironmentKey { static let defaultValue: HoverEffect = .automatic }

extension EnvironmentValues {
    public var isHoverEffectEnabled: Bool {
        get { self[HoverEnabledKey.self] }
        set { self[HoverEnabledKey.self] = newValue }
    }
    fileprivate var preferredHoverEffect: HoverEffect {
        get { self[PreferredHoverKey.self] }
        set { self[PreferredHoverKey.self] = newValue }
    }
}

/// Custom effects can wrap the standard effects without replacing the view.
public protocol CustomHoverEffect {
    associatedtype Body: CustomHoverEffect
    typealias Content = EmptyHoverEffect
    func body(content: Content) -> Body
}

public struct EmptyHoverEffect: CustomHoverEffect, Sendable {
    fileprivate let kind: HoverEffect?
    public func body(content: Content) -> Self { self }
}

extension HoverEffect: CustomHoverEffect {
    public func body(content: Content) -> EmptyHoverEffect { EmptyHoverEffect(kind: self) }
}

public struct AutomaticHoverEffect: CustomHoverEffect, Sendable {
    public init() {}
    public func body(content: Content) -> EmptyHoverEffect { .init(kind: .automatic) }
}

public struct HighlightHoverEffect: CustomHoverEffect, Sendable {
    public init() {}
    public func body(content: Content) -> EmptyHoverEffect { .init(kind: .highlight) }
}

public struct LiftHoverEffect: CustomHoverEffect, Sendable {
    public init() {}
    public func body(content: Content) -> EmptyHoverEffect { .init(kind: .lift) }
}

extension CustomHoverEffect where Self == AutomaticHoverEffect { public static var automatic: Self { Self() } }
extension CustomHoverEffect where Self == HighlightHoverEffect { public static var highlight: Self { Self() } }
extension CustomHoverEffect where Self == LiftHoverEffect { public static var lift: Self { Self() } }
extension CustomHoverEffect where Self == EmptyHoverEffect { public static var empty: Self { Self(kind: nil) } }

extension CustomHoverEffect {
    fileprivate var resolvedHover: HoverEffect? {
        if let leaf = self as? EmptyHoverEffect { return leaf.kind }
        return body(content: .empty).resolvedHover
    }
    public func hoverEffectDisabled(_ disabled: Bool = true) -> EmptyHoverEffect {
        EmptyHoverEffect(kind: disabled ? nil : resolvedHover)
    }
    public func hoverEffect(_ effect: some CustomHoverEffect, isEnabled: Bool = true) -> EmptyHoverEffect {
        EmptyHoverEffect(kind: isEnabled ? effect.resolvedHover : resolvedHover)
    }
}

extension View {
    public func hoverEffect(_ effect: HoverEffect = .automatic, isEnabled: Bool = true) -> some View {
        modifier(PointerEffect(effect: isEnabled ? effect : nil))
    }

    @_disfavoredOverload public func hoverEffect(_ effect: some CustomHoverEffect) -> some View {
        modifier(PointerEffect(effect: effect.resolvedHover))
    }

    public func defaultHoverEffect(_ effect: HoverEffect?) -> some View {
        environment(\.preferredHoverEffect, effect ?? .automatic)
    }

    public func hoverEffectDisabled(_ disabled: Bool = true) -> some View {
        environment(\.isHoverEffectEnabled, !disabled)
    }
}

private struct PointerEffect: ViewModifier {
    let effect: HoverEffect?
    @Environment(\.isHoverEffectEnabled) var enabled
    @Environment(\.preferredHoverEffect) var preferred
    @Environment(\.isEnabled) var interactive
    @State private var inside = false

    init(effect: HoverEffect?) { self.effect = effect }

    func body(content: Content) -> some View {
        let active = inside && enabled && interactive && effect != nil
        let lift = (effect == .automatic ? preferred : effect) == .lift
        return content
            .overlay {
                if active && !lift {
                    RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.12)).allowsHitTesting(false)
                }
            }
            .shadow(color: .black.opacity(active && lift ? 0.22 : 0), radius: active && lift ? 6 : 0, y: 3)
            .scaleEffect(active && lift ? 1.05 : 1)
            .animation(.easeOut(duration: 0.15), value: active)
            .onHover { inside = $0 }
    }
}
