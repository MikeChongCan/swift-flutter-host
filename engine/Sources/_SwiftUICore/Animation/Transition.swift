import Foundation

// MARK: - Custom transitions (`Transition` protocol)

public enum TransitionPhase: Equatable, Sendable {
    case willAppear, identity, didDisappear

    public var isIdentity: Bool { self == .identity }

    /// -1 before insertion, 0 when presented, 1 after removal.
    public var value: Double {
        switch self {
        case .willAppear: -1
        case .identity: 0
        case .didDisappear: 1
        }
    }
}

public struct TransitionProperties: Sendable {
    public var hasMotion: Bool
    public init(hasMotion: Bool = true) { self.hasMotion = hasMotion }
}

/// A transition described as a view modifier over its phases. The renderer animates platform
/// effects, so the body's opacity, scale, rotation and offset modifiers are extracted per phase;
/// other modifiers (e.g. blur) are ignored.
@MainActor @preconcurrency public protocol Transition {
    associatedtype Body: View
    typealias Content = PlaceholderContentView<Self>
    @ViewBuilder func body(content: Content, phase: TransitionPhase) -> Body
    static var properties: TransitionProperties { get }
}

extension Transition {
    public static var properties: TransitionProperties { TransitionProperties() }

    public func combined<T: Transition>(with other: T) -> AnyTransition {
        AnyTransition(self).combined(with: AnyTransition(other))
    }

    public func animation(_ animation: Animation?) -> AnyTransition {
        AnyTransition(self).animation(animation)
    }
}

@MainActor protocol _TransitionEffectSource {
    func _accumulate(into effect: inout AnyTransition.Effect)
}

extension ModifiedContent: _TransitionEffectSource {
    func _accumulate(into effect: inout AnyTransition.Effect) {
        (content as? _TransitionEffectSource)?._accumulate(into: &effect)
        // Custom view modifiers contribute the effects in their bodies.
        if let viewModifier = modifier as? any ViewModifier, let body = _modifierBody(viewModifier) as? _TransitionEffectSource {
            body._accumulate(into: &effect)
            return
        }
        switch modifier {
        case let opacity as _OpacityEffect:
            effect.opacity *= opacity.opacity
        case let transform as _TransformEffect:
            if transform.scale != CGSize(width: 1, height: 1) || transform.rotation != 0 { effect.scaleAnchor = transform.anchor }
            effect.scale.width *= transform.scale.width
            effect.scale.height *= transform.scale.height
            effect.rotationDegrees += transform.rotation
            effect.offset.width += transform.offset.width
            effect.offset.height += transform.offset.height
        case let offset as _OffsetEffect:
            effect.offset.width += offset.offset.width
            effect.offset.height += offset.offset.height
        case let report as _UnsupportedModifier:
            if let name = report.name { UnsupportedNotes.shared.add(name) }
        default:
            UnsupportedNotes.shared.add("AnyTransition.modifier effect")
        }
    }
}

extension _ConditionalContent: _TransitionEffectSource {
    func _accumulate(into effect: inout AnyTransition.Effect) {
        switch storage {
        case .trueContent(let content): (content as? _TransitionEffectSource)?._accumulate(into: &effect)
        case .falseContent(let content): (content as? _TransitionEffectSource)?._accumulate(into: &effect)
        }
    }
}

extension AnyTransition {
    @MainActor public init<T: Transition>(_ transition: T) {
        func effect(_ phase: TransitionPhase) -> Effect {
            var effect = Effect.identity
            (transition.body(content: PlaceholderContentView(content: EmptyView()), phase: phase) as? _TransitionEffectSource)?._accumulate(into: &effect)
            return effect
        }
        self.init(insertion: effect(.willAppear), removal: effect(.didDisappear))
    }
}

extension View {
    public func transition<T: Transition>(_ transition: T) -> some View {
        self.transition(AnyTransition(transition))
    }
}

/// A custom modifier's body applied to placeholder content (nil for primitive modifiers).
@MainActor
func _modifierBody<M: ViewModifier>(_ modifier: M) -> Any? {
    guard M.Body.self != Never.self else { return nil }
    return modifier.body(content: _ViewModifier_Content<M>())
}

extension _ViewModifier_Content: _TransitionEffectSource {
    func _accumulate(into effect: inout AnyTransition.Effect) {}
}

extension AnyTransition {
    /// A transition from `active` (inserted/removed) to `identity` (presented); the modifiers'
    /// opacity, scale, rotation and offset effects animate.
    public static func modifier<E: ViewModifier>(active: E, identity: E) -> AnyTransition {
        // Factories may be nonisolated. A modifier body still needs a main-thread UI call.
        guard Thread.isMainThread else { return _noteUnsupported(.identity, true, "AnyTransition.modifier off main thread") }
        // The checked, synchronous call below does not transfer these values to another thread.
        nonisolated(unsafe) let active = active, identity = identity
        return _onMainActor {
            var effect = Effect.identity
            EmptyView().modifier(active)._accumulate(into: &effect)
            var presented = Effect.identity
            EmptyView().modifier(identity)._accumulate(into: &presented)
            return _noteUnsupported(AnyTransition(effect), presented != .identity, "AnyTransition.modifier nonidentity endpoint")
        }
    }
}
