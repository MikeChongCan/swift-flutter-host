/// The elementwise animation vector for a tuple of values.
@frozen
public struct AnimatableValues<each Value: VectorArithmetic>: VectorArithmetic {
    public var value: (repeat each Value)

    public init(_ values: repeat each Value) {
        value = (repeat each values)
    }

    public static var zero: Self { Self(repeat (each Value).zero) }

    public static func + (lhs: Self, rhs: Self) -> Self {
        Self(repeat ((each lhs.value) + (each rhs.value)))
    }

    public static func - (lhs: Self, rhs: Self) -> Self {
        Self(repeat ((each lhs.value) - (each rhs.value)))
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        for (left, right) in repeat (each lhs.value, each rhs.value) {
            if left != right { return false }
        }
        return true
    }

    public mutating func scale(by rhs: Double) {
        value = (repeat (each value).scaled(by: rhs))
    }

    public var magnitudeSquared: Double {
        var magnitude = 0.0
        for element in repeat each value { magnitude += element.magnitudeSquared }
        return magnitude
    }
}

extension AnimatableValues: Sendable where repeat each Value: Sendable {}

// Lets the generated witness name the associated type of an annotated field.
public typealias _AnimatableDataOf<Value: Animatable> = Value.AnimatableData
