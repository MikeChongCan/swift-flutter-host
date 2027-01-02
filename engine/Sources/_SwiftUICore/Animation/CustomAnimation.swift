import Foundation

/// A custom animation curve: returns the current value of `value` (the change being animated)
/// `time` seconds in, or nil when finished.
public protocol CustomAnimation: Hashable, Sendable {
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V?
    func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V?
    func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool
}

extension CustomAnimation {
    public func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? { nil }
    public func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool { false }
}

/// Per-animation storage for custom animations.
public protocol AnimationStateKey {
    associatedtype Value
    static var defaultValue: Value { get }
}

public struct AnimationState<Value: VectorArithmetic> {
    var storage: [ObjectIdentifier: Any] = [:]
    public init() {}
    public subscript<K: AnimationStateKey>(key: K.Type) -> K.Value {
        get { storage[ObjectIdentifier(key)] as? K.Value ?? K.defaultValue }
        set { storage[ObjectIdentifier(key)] = newValue }
    }
}

public struct AnimationContext<Value: VectorArithmetic> {
    public var state: AnimationState<Value>
    public var isLogicallyComplete: Bool
    public var environment: EnvironmentValues { EnvironmentValues() }

    init() {
        state = AnimationState()
        isLogicallyComplete = false
    }
}

/// Type-erased custom animation (compared by value).
struct _AnyCustomAnimation: Hashable, @unchecked Sendable {
    let base: AnyHashable
    let sample: (TimeInterval) -> Double?

    init<A: CustomAnimation>(_ animation: A) {
        base = AnyHashable(animation)
        sample = { time in
            var context = AnimationContext<Double>()
            return animation.animate(value: 1.0, time: time, context: &context)
        }
    }

    /// Progress of a unit change at `time` (nil when finished).
    func progress(at time: TimeInterval) -> Double? { sample(time) }

    /// When the curve finishes (searched up to 10 s); used to schedule follow-up work.
    var estimatedDuration: Double {
        var time = 0.0
        while time < 10, sample(time) != nil { time += 1.0 / 60 }
        return max(time, 1.0 / 60)
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.base == rhs.base }
    func hash(into hasher: inout Hasher) { hasher.combine(base) }
}

extension AnimationContext {
    public func withState<T: VectorArithmetic>(_ state: AnimationState<T>) -> AnimationContext<T> {
        var result = AnimationContext<T>()
        result.state = state
        result.isLogicallyComplete = isLogicallyComplete
        return result
    }
}

extension Animation: CustomAnimation, CustomDebugStringConvertible, CustomReflectable {
    public var base: any CustomAnimation {
        if case .custom(let custom) = curve, delay == 0, speed == 1, repeatCount == 1,
           let original = custom.base.base as? any CustomAnimation { return original }
        return self
    }

    public var customMirror: Mirror {
        Mirror(self, children: ["curve": curve, "duration": duration, "delay": delay, "speed": speed,
                               "initialVelocity": initialVelocity, "repeatCount": repeatCount as Any,
                               "autoreverses": autoreverses])
    }

    public var debugDescription: String {
        "Animation(\(curve), duration: \(duration), delay: \(delay), speed: \(speed), repetitions: \(repeatCount.map(String.init) ?? "forever"), autoreverses: \(autoreverses))"
    }

    public func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        if case .custom(let custom) = curve, let original = custom.base.base as? any CustomAnimation {
            guard time >= delay else { return .zero }
            return original.animate(value: value, time: (time - delay) * speed, context: &context)
        }
        let sample = sample(at: time)
        return sample.finished ? nil : value.scaled(by: sample.progress)
    }

    public func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? {
        guard time >= delay else { return .zero }
        let elapsed = (time - delay) * speed
        if case .custom(let custom) = curve, let original = custom.base.base as? any CustomAnimation {
            return original.velocity(value: value, time: elapsed, context: context)?.scaled(by: speed)
        }
        guard duration > 0, repeatCount.map({ elapsed < Double($0) * duration }) ?? true else { return nil }
        let local = elapsed.truncatingRemainder(dividingBy: duration)
        let reversed = autoreverses && (elapsed / duration).rounded(.down).truncatingRemainder(dividingBy: 2) == 1
        let rate: Double
        switch curve {
        case .linear: rate = 1 / duration
        case .bezier(let x1, let y1, let x2, let y2):
            let curve = UnitCurve.bezier(startControlPoint: .init(x: x1, y: y1), endControlPoint: .init(x: x2, y: y2))
            rate = curve.velocity(at: local / duration) / duration
        case .spring(let response, let damping):
            rate = Spring(response: response, dampingRatio: damping).velocity(target: 1.0, initialVelocity: initialVelocity, time: local)
        case .custom: return nil
        }
        return value.scaled(by: rate * speed * (reversed ? -1 : 1))
    }

    public func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval,
                                                  context: inout AnimationContext<V>) -> Bool {
        if case .custom(let custom) = curve, let original = custom.base.base as? any CustomAnimation {
            return original.shouldMerge(previous: previous, value: value, time: time, context: &context)
        }
        if case .spring = curve, case .spring = previous.curve { return true }
        return false
    }
}
