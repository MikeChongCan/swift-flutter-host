import Foundation

extension Spring {
    /// The two fundamental solutions of x'' + 2ζωx' + ω²x = 0.
    /// One starts at unit displacement and one at unit velocity.
    private func coefficients(at time: Double) -> (displacement: Double, impulse: Double) {
        let omega = 2 * Double.pi / response
        let decay = dampingRatio * omega
        if dampingRatio < 1 {
            let frequency = omega * sqrt(1 - dampingRatio * dampingRatio)
            let envelope = exp(-decay * time)
            let impulse = envelope * sin(frequency * time) / frequency
            return (envelope * cos(frequency * time) + decay * impulse, impulse)
        }
        if dampingRatio == 1 {
            let envelope = exp(-omega * time)
            return (envelope * (1 + omega * time), envelope * time)
        }
        // Separate exponentials avoid overflow from cosh for large times.
        let frequency = omega * sqrt(dampingRatio * dampingRatio - 1)
        let slow = exp(-omega * omega / (decay + frequency) * time)
        let fast = exp(-(decay + frequency) * time)
        let impulse = (slow - fast) / (2 * frequency)
        return ((slow + fast) / 2 + decay * impulse, impulse)
    }

    public func value<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time: Double) -> V {
        let (d, i) = coefficients(at: time)
        return target.scaled(by: 1 - d) + initialVelocity.scaled(by: i)
    }

    public func velocity<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, time: Double) -> V {
        let (d, i) = coefficients(at: time)
        return target.scaled(by: stiffness / mass * i) + initialVelocity.scaled(by: d - damping / mass * i)
    }

    public func force<V: VectorArithmetic>(target: V, position: V, velocity: V) -> V {
        (target - position).scaled(by: stiffness) - velocity.scaled(by: damping)
    }

    public func update<V: VectorArithmetic>(value: inout V, velocity: inout V, target: V, deltaTime: TimeInterval) {
        let distance = target - value
        let step = self.value(target: distance, initialVelocity: velocity, time: deltaTime)
        velocity = self.velocity(target: distance, initialVelocity: velocity, time: deltaTime)
        value += step
    }

    public init(settlingDuration: TimeInterval, dampingRatio: Double, epsilon: Double = 0.001) {
        let unit = Spring(response: 1, dampingRatio: dampingRatio)
        let duration = unit.settlingDuration(target: 1.0, epsilon: epsilon)
        guard duration > 0, duration.isFinite, settlingDuration > 0, settlingDuration.isFinite else {
            self = unit
            UnsupportedNotes.shared.add("Spring: invalid settling parameters")
            return
        }
        self.init(response: settlingDuration / duration, dampingRatio: dampingRatio)
    }

    public func settlingDuration<V: VectorArithmetic>(target: V, initialVelocity: V = .zero, epsilon: Double) -> TimeInterval {
        let distance = sqrt(target.magnitudeSquared)
        let speed = sqrt(initialVelocity.magnitudeSquared)
        guard distance > 0 || speed > 0 else { return 0 }
        guard dampingRatio > 0, epsilon > 0 else { return .infinity }
        let omega = 2 * Double.pi / response
        let decay = dampingRatio * omega
        if dampingRatio < 1 {
            let frequency = omega * sqrt(1 - dampingRatio * dampingRatio)
            let amplitude = hypot(distance, (speed + decay * distance) / frequency)
            return max(0, log(amplitude / epsilon) / decay)
        }

        // Bound both terms by the slower exponential, starting after the peak.
        let rate = omega / (dampingRatio + sqrt(dampingRatio * dampingRatio - 1))
        func envelope(_ time: Double) -> Double {
            (distance + (speed + decay * distance) * time) * exp(-rate * time)
        }
        var low = max(0, 1 / rate - distance / (speed + decay * distance))
        if envelope(low) <= epsilon { return 0 }
        var high = max(low, 1 / rate)
        while envelope(high) > epsilon { high *= 2 }
        for _ in 0..<48 {
            let mid = (low + high) / 2
            if envelope(mid) > epsilon { low = mid } else { high = mid }
        }
        return high
    }

    @MainActor public func value<V: Animatable>(fromValue: V, toValue: V, initialVelocity: V, time: TimeInterval) -> V {
        var result = fromValue
        result.animatableData += value(target: toValue.animatableData - fromValue.animatableData,
                                       initialVelocity: initialVelocity.animatableData, time: time)
        return result
    }

    @MainActor public func velocity<V: Animatable>(fromValue: V, toValue: V, initialVelocity: V, time: TimeInterval) -> V {
        var result = initialVelocity
        result.animatableData = velocity(target: toValue.animatableData - fromValue.animatableData,
                                         initialVelocity: initialVelocity.animatableData, time: time)
        return result
    }

    @MainActor public func force<V: Animatable>(fromValue: V, toValue: V, position: V, velocity: V) -> V {
        var result = fromValue
        result.animatableData = force(target: toValue.animatableData, position: position.animatableData, velocity: velocity.animatableData)
        return result
    }

    @MainActor public func settlingDuration<V: Animatable>(fromValue: V, toValue: V, initialVelocity: V, epsilon: Double) -> TimeInterval {
        settlingDuration(target: toValue.animatableData - fromValue.animatableData, initialVelocity: initialVelocity.animatableData, epsilon: epsilon)
    }
}

extension Animation {
    public static func interpolatingSpring(_ spring: Spring, initialVelocity: Double = 0) -> Animation {
        var animation = Animation.spring(spring)
        animation.initialVelocity = initialVelocity
        return animation
    }

    public static func interactiveSpring(duration: TimeInterval, extraBounce: Double = 0, blendDuration: TimeInterval = 0.25) -> Animation {
        interactiveSpring(response: duration, dampingFraction: max(0, 0.86 - extraBounce), blendDuration: blendDuration)
    }
}
