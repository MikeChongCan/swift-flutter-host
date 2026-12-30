import Foundation

public struct IdentityTransition: Transition {
    nonisolated public init() {}
    public static var properties: TransitionProperties { .init(hasMotion: false) }

    public func body(content: Content, phase: TransitionPhase) -> some View { content }
}

public struct OpacityTransition: Transition {
    nonisolated public init() {}
    public static var properties: TransitionProperties { .init(hasMotion: false) }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.opacity(phase.isIdentity ? 1 : 0)
    }
}

public struct ScaleTransition: Transition {
    public var scale: Double
    public var anchor: UnitPoint

    nonisolated public init(_ scale: Double = 0, anchor: UnitPoint = .center) {
        self.scale = scale
        self.anchor = anchor
    }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.scaleEffect(phase.isIdentity ? 1 : CGFloat(scale), anchor: anchor)
    }
}

public struct OffsetTransition: Transition {
    public var offset: CGSize

    nonisolated public init(_ offset: CGSize) { self.offset = offset }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.offset(phase.isIdentity ? .zero : offset)
    }
}

/// Resolve moves against the size at the time of insertion/removal. Direct
/// applications of a transition use the same fractions as the renderer.
struct _TransitionMove: PlatformEffectModifier {
    let fraction: CGSize
    static var hasActions: Bool { false }
    static var pathComponent: String { "transitionMove" }

    func effect(size: CGSize) -> DisplayEffect {
        .transform(offset: CGSize(width: size.width * fraction.width, height: size.height * fraction.height),
                   scale: CGSize(width: 1, height: 1), rotationDegrees: 0, anchor: .center)
    }
}

public struct MoveTransition: Transition {
    public var edge: Edge
    nonisolated public init(edge: Edge) { self.edge = edge }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(_TransitionMove(fraction: phase.isIdentity ? .zero : AnyTransition.move(edge: edge).insertion.relativeOffset))
    }
}

public struct SlideTransition: Transition {
    nonisolated public init() {}

    public func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(_TransitionMove(fraction: CGSize(width: phase.value, height: 0)))
    }
}

public struct PushTransition: Transition {
    public var edge: Edge
    nonisolated public init(edge: Edge) { self.edge = edge }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        let from = AnyTransition.move(edge: edge).insertion.relativeOffset
        let offset = CGSize(width: -phase.value * from.width, height: -phase.value * from.height)
        content.modifier(_TransitionMove(fraction: offset)).opacity(phase.isIdentity ? 1 : 0)
    }
}

public struct AsymmetricTransition<Insertion: Transition, Removal: Transition>: Transition {
    public var insertion: Insertion
    public var removal: Removal

    public init(insertion: Insertion, removal: Removal) {
        self.insertion = insertion
        self.removal = removal
    }

    public static var properties: TransitionProperties {
        .init(hasMotion: Insertion.properties.hasMotion || Removal.properties.hasMotion)
    }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        if phase == .didDisappear {
            removal.body(content: .init(content: content), phase: phase)
        } else {
            insertion.body(content: .init(content: content), phase: phase)
        }
    }
}

extension Transition where Self == IdentityTransition {
    public static var identity: Self { Self() }
}

extension Transition where Self == OpacityTransition {
    public static var opacity: Self { Self() }
}

extension Transition where Self == ScaleTransition {
    public static var scale: Self { Self() }
    public static func scale(_ scale: Double, anchor: UnitPoint = .center) -> Self { Self(scale, anchor: anchor) }
}

extension Transition where Self == OffsetTransition {
    public static func offset(_ offset: CGSize) -> Self { Self(offset) }
    public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> Self { Self(CGSize(width: x, height: y)) }
}

extension Transition where Self == MoveTransition {
    public static func move(edge: Edge) -> Self { Self(edge: edge) }
}

extension Transition where Self == SlideTransition {
    public static var slide: Self { Self() }
}

extension Transition where Self == PushTransition {
    public static func push(from edge: Edge) -> Self { Self(edge: edge) }
}
