import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public protocol VectorArithmetic: AdditiveArithmetic {
    mutating func scale(by rhs: Double)
    var magnitudeSquared: Double { get }
}

extension VectorArithmetic {
    public func scaled(by rhs: Double) -> Self {
        var copy = self
        copy.scale(by: rhs)
        return copy
    }

    public mutating func interpolate(towards other: Self, amount: Double) {
        self = interpolated(towards: other, amount: amount)
    }

    public func interpolated(towards other: Self, amount: Double) -> Self {
        Self.interpolate(self, other, amount)
    }

    /// `from + (to - from) * progress`.
    static func interpolate(_ from: Self, _ to: Self, _ progress: Double) -> Self {
        from + (to - from).scaled(by: progress)
    }
}

extension Double: VectorArithmetic {
    public mutating func scale(by rhs: Double) { self *= rhs }
    public var magnitudeSquared: Double { self * self }
}

extension Float: VectorArithmetic {
    public mutating func scale(by rhs: Double) { self *= Float(rhs) }
    public var magnitudeSquared: Double { Double(self * self) }
}

extension CGFloat: VectorArithmetic {
    public mutating func scale(by rhs: Double) { self *= CGFloat(rhs) }
    public var magnitudeSquared: Double { Double(self * self) }
}

public struct EmptyAnimatableData: VectorArithmetic, Sendable {
    public init() {}
    public static var zero: EmptyAnimatableData { EmptyAnimatableData() }
    public static func + (lhs: Self, rhs: Self) -> Self { lhs }
    public static func - (lhs: Self, rhs: Self) -> Self { lhs }
    public mutating func scale(by rhs: Double) {}
    public var magnitudeSquared: Double { 0 }
}

public struct AnimatablePair<First: VectorArithmetic, Second: VectorArithmetic>: VectorArithmetic {
    public var first: First
    public var second: Second

    public init(_ first: First, _ second: Second) {
        self.first = first
        self.second = second
    }

    public static var zero: Self { Self(.zero, .zero) }
    public static func + (lhs: Self, rhs: Self) -> Self { Self(lhs.first + rhs.first, lhs.second + rhs.second) }
    public static func - (lhs: Self, rhs: Self) -> Self { Self(lhs.first - rhs.first, lhs.second - rhs.second) }
    public mutating func scale(by rhs: Double) {
        first.scale(by: rhs)
        second.scale(by: rhs)
    }
    public var magnitudeSquared: Double { first.magnitudeSquared + second.magnitudeSquared }
}

extension AnimatablePair: Sendable where First: Sendable, Second: Sendable {}

/// Types whose `animatableData` the graph interpolates frame by frame (body re-evaluated per
/// frame, exactly like SwiftUI).
@MainActor @preconcurrency
public protocol Animatable {
    associatedtype AnimatableData: VectorArithmetic
    var animatableData: AnimatableData { get set }
}

@attached(member, names: named(animatableData))
@attached(extension, conformances: Animatable)
public macro Animatable() = #externalMacro(module: "SwiftUIMacros", type: "AnimatableMacro")

@attached(accessor, names: named(willSet))
public macro AnimatableIgnored() = #externalMacro(module: "SwiftUIMacros", type: "AnimatableIgnoredMacro")

extension Animatable where AnimatableData == EmptyAnimatableData {
    public var animatableData: EmptyAnimatableData {
        get { EmptyAnimatableData() }
        set {}
    }
}

extension Animatable where Self: VectorArithmetic {
    public var animatableData: Self {
        get { self }
        set { self = newValue }
    }
}

extension CGPoint: Animatable {
    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(x, y) }
        set { (x, y) = (newValue.first, newValue.second) }
    }
}

extension CGSize: Animatable {
    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(width, height) }
        set { (width, height) = (newValue.first, newValue.second) }
    }
}

extension CGRect: Animatable {
    public var animatableData: AnimatablePair<CGPoint.AnimatableData, CGSize.AnimatableData> {
        get { AnimatablePair(origin.animatableData, size.animatableData) }
        set { (origin.animatableData, size.animatableData) = (newValue.first, newValue.second) }
    }
}

extension Angle: Animatable {
    public var animatableData: Double {
        get { radians }
        set { radians = newValue }
    }
}

/// A modifier whose `animatableData` is interpolated (deprecated in SwiftUI but still common).
public protocol AnimatableModifier: Animatable, ViewModifier {}

// MARK: - Runtime support

/// Additive animation state (like SwiftUI): every animated change adds a layer animating its own
/// delta; earlier layers keep running, so retargeting mid-flight (e.g. on every mouse move)
/// keeps the motion's velocity instead of restarting from rest.
@MainActor
private struct AnimatorState<Data: VectorArithmetic> {
    struct Layer {
        var delta: Data
        var animation: Animation
        var start: Double
    }
    var target: Data?
    var layers: [Layer] = []
    var isRunning: Bool { !layers.isEmpty }
}

private let animatables = ConformanceIndex((any Animatable).self)

/// If `V` is `Animatable` with non-empty data, returns an attribute that interpolates the value's
/// `animatableData` whenever it changes in an animated transaction.
@MainActor
func animatedIfNeeded<V>(_ value: Attribute<V>, host: ViewGraph, scope: AnimationScope?, subgraph: Subgraph) -> Attribute<V> {
    guard animatables.mayContain(V.self), let animatable = V.self as? any Animatable.Type else { return value }
    func open<A: Animatable>(_: A.Type) -> Attribute<V> {
        guard A.AnimatableData.self != EmptyAnimatableData.self else { return value }
        let typed = unsafeBitCast(value, to: Attribute<A>.self)
        return unsafeBitCast(makeAnimator(typed, host: host, scope: scope, subgraph: subgraph), to: Attribute<V>.self)
    }
    return open(animatable)
}

@MainActor
private func makeAnimator<A: Animatable>(_ source: Attribute<A>, host: ViewGraph, scope: AnimationScope?, subgraph: Subgraph) -> Attribute<A> {
    var state = AnimatorState<A.AnimatableData>()
    var baseline = state
    var sequence = -1
    subgraph.onDestroy { [weak host] in
        if state.isRunning { host?.animatorStopped() }
        state.layers.removeAll()
    }
    let attribute = Attribute<A>(subgraph) { [unowned host] in
        var value = source.value
        let target = value.animatableData
        // A layout may try multiple targets before one commit. Each retarget
        // starts from the same visible motion, including any interrupted layers.
        let wasRunning = state.isRunning
        if state.target != target {
            if sequence == host.updateSequence {
                state = baseline
            } else {
                sequence = host.updateSequence
                baseline = state
            }
        }
        defer {
            state.target = target
            if state.isRunning != wasRunning {
                if state.isRunning { host.animatorStarted() } else { host.animatorStopped() }
            }
        }
        guard let previous = state.target else { return value }
        if previous != target {
            let transaction = scope?.resolve(host.currentTransaction) ?? host.currentTransaction
            if let animation = transaction.animation, !transaction.disablesAnimations {
                var delta = target
                delta -= previous
                state.layers.append(AnimatorState.Layer(delta: delta, animation: animation, start: host.now))
                // Bound rapid retargeting: the oldest layers settle immediately.
                if state.layers.count > 24 { state.layers.removeFirst(state.layers.count - 24) }
            } else {
                state.layers.removeAll()
            }
        }
        guard state.isRunning else { return value }
        let time = host.animationTime.value
        var presented = target
        state.layers.removeAll { layer in
            let (progress, finished) = layer.animation.sample(at: time - layer.start)
            if finished { return true }
            var remaining = layer.delta
            remaining.scale(by: 1 - progress)
            presented -= remaining
            return false
        }
        guard state.isRunning else { return value }
        value.animatableData = presented
        return value
    }
    attribute.setLabel("animator \(A.self)")
    return attribute
}
