import Foundation
import Testing
@testable import _SwiftUICore

@MainActor
struct SpringMotionTests {
    @Test func integrationAndDerivativeAgreeAcrossDampingRegimes() {
        for ratio in [0.3, 1.0, 1.8] {
            let spring = Spring(response: 0.8, dampingRatio: ratio)
            var x = 2.0, v = -1.0
            #expect(spring.velocity(target: 5.0, initialVelocity: v, time: 0) == v)
            for _ in 0..<10 { spring.update(value: &x, velocity: &v, target: 7, deltaTime: 0.02) }
            let expected = spring.value(target: 5.0, initialVelocity: -1, time: 0.2)
            #expect(abs(x - 2 - expected) < 0.00001)
            let later = spring.value(target: 5.0, initialVelocity: -1, time: 0.200001)
            #expect(abs((later - expected) / 0.000001 - v) < 0.001)
            let calibrated = Spring(settlingDuration: 0.75, dampingRatio: ratio)
            #expect(abs(calibrated.settlingDuration(target: 1.0, epsilon: 0.001) - 0.75) < 0.00001)
            #expect(abs(calibrated.value(fraction: 0.75) - 1) <= 0.00101)
        }
    }

    @Test func overdampedAnimationContinuesPastItsResponse() {
        let spring = Spring(response: 1, dampingRatio: 5)
        let animation = Animation.spring(response: 1, dampingFraction: 5)
        #expect(animation._effectiveDuration == spring.settlingDuration)
        let before = animation.sample(at: 0.99), after = animation.sample(at: 1.01)
        #expect(!after.finished && after.progress > before.progress && after.progress - before.progress < 0.01)
        #expect(abs(after.progress - spring.value(fraction: 1.01)) < 0.00001)
        #expect(animation.sample(at: spring.settlingDuration).finished)
    }

    @Test func massAndVectorInputs() {
        let spring = Spring(mass: 2, stiffness: 8, damping: 4)
        #expect(spring.force(target: 10.0, position: 4, velocity: 2) == 40)
        let from = Angle.radians(3), to = Angle.radians(8), speed = Angle.radians(-1)
        #expect(spring.value(fromValue: from, toValue: to, initialVelocity: speed, time: 0) == from)
        #expect(spring.velocity(fromValue: from, toValue: to, initialVelocity: speed, time: 0) == speed)
        #expect(spring.force(fromValue: from, toValue: to, position: from, velocity: speed).radians == 44)
        #expect(spring.settlingDuration(fromValue: from, toValue: to, initialVelocity: speed, epsilon: 0.01) > 0)
        #expect(spring.settlingDuration(target: 0.0, epsilon: 0.01) == 0)
        #expect(Spring(response: 1, dampingRatio: 0).settlingDuration(target: 1.0, epsilon: 0.01).isInfinite)
        let animation = Animation.interpolatingSpring(spring, initialVelocity: 3)
        #expect(animation.sample(at: 0.1).progress > Animation.spring(spring).sample(at: 0.1).progress)
        #expect(Animation.interactiveSpring(duration: 0.3) == .interactiveSpring(response: 0.3))
        #expect(UnitCurve.linear.velocity(at: 0.1) == 1)
        #expect(UnitCurve.easeInOut.velocity(at: 0.5) > 1)
    }
}

extension SpringMotionTests {
    struct CountKey: AnimationStateKey { static var defaultValue: Int { 0 } }

    struct Ramp: CustomAnimation {
        func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
            context.state[CountKey.self] += 1
            return time >= 1 ? nil : value.scaled(by: time)
        }

        func velocity<V: VectorArithmetic>(value: V, time: TimeInterval, context: AnimationContext<V>) -> V? {
            value
        }

        func shouldMerge<V: VectorArithmetic>(previous: Animation, value: V, time: TimeInterval, context: inout AnimationContext<V>) -> Bool {
            previous == .linear && context.state[CountKey.self] > 0
        }
    }

    @Test func customSamplingPreservesTypedStateAndSpeed() {
        var context = AnimationContext<Double>()
        let custom = Animation(Ramp())
        #expect(custom.base is Ramp)
        let fast = custom.speed(2).delay(1)
        let waiting = fast.animate(value: 6.0, time: 0.75, context: &context)
        let half = fast.animate(value: 6.0, time: 1.25, context: &context)
        #expect(waiting == 0 && half == 3 && context.state[CountKey.self] == 1)
        #expect(fast.velocity(value: 6.0, time: 1.25, context: context) == 12)
        let merge = fast.shouldMerge(previous: .linear, value: 6.0, time: 1.25, context: &context)
        #expect(merge)
        context.isLogicallyComplete = true
        var state = AnimationState<Float>()
        state[CountKey.self] = 9
        let next = context.withState(state)
        #expect(next.isLogicallyComplete && next.state[CountKey.self] == 9)
    }

    @Test func builtinSamplingRespectsReversalAndCompletion() {
        var context = AnimationContext<Double>()
        let animation = Animation.linear(duration: 2).repeatCount(2)
        let first = animation.animate(value: 10.0, time: 1, context: &context)
        let end = animation.animate(value: 10.0, time: 4, context: &context)
        #expect(first == 5 && end == nil)
        #expect(animation.velocity(value: 10.0, time: 3, context: context) == -5)
        #expect(animation.velocity(value: 10.0, time: 4, context: context) == nil)
        #expect(animation.debugDescription.contains("duration: 2"))
        #expect(animation.customMirror.children.contains { $0.label == "speed" })
        let spring = Spring(settlingDuration: 2, dampingRatio: 0.6)
        #expect(abs(spring.settlingDuration - 2) < 0.00001)
        #expect(Animation.spring(spring).velocity(value: 1.0, time: 0.1, context: context) == spring.velocity(target: 1.0, time: 0.1))
    }
}
