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
/// effects, including an animatable clip shape shared by both endpoints.
@MainActor @preconcurrency public protocol Transition {
    associatedtype Body: View
    typealias Content = PlaceholderContentView<Self>
    @ViewBuilder func body(content: Content, phase: TransitionPhase) -> Body
    static var properties: TransitionProperties { get }
}

extension Transition {
    public static var properties: TransitionProperties { TransitionProperties() }

    public func apply<V: View>(content: V, phase: TransitionPhase) -> some View {
        body(content: PlaceholderContentView(content: content), phase: phase)
    }

    public func combined<T: Transition>(with other: T) -> AnyTransition {
        AnyTransition(self).combined(with: AnyTransition(other))
    }

    public func animation(_ animation: Animation?) -> AnyTransition {
        AnyTransition(self).animation(animation)
    }
}

/// Sample the shape itself, so changes of path topology and nonlinear geometry
/// follow its animatable data. Coordinates are local to the whole transitioning view.
@MainActor final class TransitionClip: Equatable {
    let path: (CGRect, Double) -> Path

    init?<S: Shape>(active: S, identity: any Shape, style: FillStyle = FillStyle()) {
        guard let identity = identity as? S, S.AnimatableData.self != EmptyAnimatableData.self else { return nil }
        path = { rect, progress in
            var shape = active
            shape.animatableData = .interpolate(active.animatableData, identity.animatableData, progress)
            return shape.path(in: rect).withClipStyle(style)
        }
    }

    nonisolated static func == (lhs: TransitionClip, rhs: TransitionClip) -> Bool { lhs === rhs }
}

@MainActor private protocol _TransitionClipSource {
    var transitionShape: any Shape { get }
    var style: FillStyle { get }
}

extension _ClipEffect: _TransitionClipSource {
    fileprivate var transitionShape: any Shape { shape }
}

@MainActor struct _TransitionParts {
    var effect = AnyTransition.Effect.identity
    var shape: (any Shape)?
    var clipStyle = FillStyle()

    func paired(with identity: Self) -> AnyTransition.Effect {
        var result = effect
        if let shape, let target = identity.shape {
            if clipStyle != identity.clipStyle { UnsupportedNotes.shared.add("transition with changing clip fill style") }
            result.clip = TransitionClip(active: shape, identity: target, style: identity.clipStyle)
        }
        if result.clip == nil && (shape != nil || identity.shape != nil) {
            UnsupportedNotes.shared.add("transition with incompatible or nonanimatable clips")
        }
        return result
    }
}

@MainActor protocol _TransitionEffectSource {
    func _accumulate(into parts: inout _TransitionParts)
}

extension ModifiedContent: _TransitionEffectSource {
    func _accumulate(into parts: inout _TransitionParts) {
        (content as? _TransitionEffectSource)?._accumulate(into: &parts)
        if let endpoint = modifier as? _SymbolTransitionEndpoint {
            parts.effect.symbol = endpoint.frame
            return
        }
        // Custom view modifiers contribute the effects in their bodies.
        if let viewModifier = modifier as? any ViewModifier, let body = _modifierBody(viewModifier) as? _TransitionEffectSource {
            body._accumulate(into: &parts)
            return
        }
        switch modifier {
        case let opacity as _OpacityEffect:
            parts.effect.opacity *= opacity.opacity
        case let transform as _TransformEffect:
            if transform.scale != CGSize(width: 1, height: 1) || transform.rotation != 0 { parts.effect.scaleAnchor = transform.anchor }
            parts.effect.scale.width *= transform.scale.width
            parts.effect.scale.height *= transform.scale.height
            parts.effect.rotationDegrees += transform.rotation
            parts.effect.offset.width += transform.offset.width
            parts.effect.offset.height += transform.offset.height
        case let layer as _LayerEffect:
            if case .blur(let radius, let opaque) = layer.value, !opaque {
                parts.effect.blurRadius = hypot(parts.effect.blurRadius, radius)
            } else {
                UnsupportedNotes.shared.add("transition layer effect")
            }
        case let move as _TransitionMove:
            parts.effect.relativeOffset.width += move.fraction.width
            parts.effect.relativeOffset.height += move.fraction.height
        case let offset as _OffsetEffect:
            parts.effect.offset.width += offset.offset.width
            parts.effect.offset.height += offset.offset.height
        case let clip as _TransitionClipSource:
            if parts.shape != nil { UnsupportedNotes.shared.add("transition with multiple clips") }
            parts.shape = clip.transitionShape
            parts.clipStyle = clip.style
        case let report as _UnsupportedModifier:
            if let name = report.name { UnsupportedNotes.shared.add(name) }
        default:
            UnsupportedNotes.shared.add("AnyTransition.modifier effect")
        }
    }
}

extension _ConditionalContent: _TransitionEffectSource {
    func _accumulate(into parts: inout _TransitionParts) {
        switch storage {
        case .trueContent(let content): (content as? _TransitionEffectSource)?._accumulate(into: &parts)
        case .falseContent(let content): (content as? _TransitionEffectSource)?._accumulate(into: &parts)
        }
    }
}

extension AnyTransition {
    @MainActor public init<T: Transition>(_ transition: T) {
        func parts(_ phase: TransitionPhase) -> _TransitionParts {
            var parts = _TransitionParts()
            (transition.body(content: PlaceholderContentView(content: EmptyView()), phase: phase) as? _TransitionEffectSource)?._accumulate(into: &parts)
            return parts
        }
        let identity = parts(.identity)
        self.init(insertion: parts(.willAppear).paired(with: identity), removal: parts(.didDisappear).paired(with: identity))
    }
}

extension View {
    @_disfavoredOverload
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
    func _accumulate(into parts: inout _TransitionParts) {}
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
            var start = _TransitionParts(), end = _TransitionParts()
            EmptyView().modifier(active)._accumulate(into: &start)
            EmptyView().modifier(identity)._accumulate(into: &end)
            return _noteUnsupported(AnyTransition(start.paired(with: end)), end.effect != .identity, "AnyTransition.modifier nonidentity endpoint")
        }
    }
}
