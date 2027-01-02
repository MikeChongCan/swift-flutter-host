import Foundation

extension Angle {
    public init() { self = .zero }
    public var magnitude: Double { abs(radians) }
    public mutating func negate() { radians.negate() }
    public static prefix func - (value: Self) -> Self { .radians(-value.radians) }
    public static func + (lhs: Self, rhs: Self) -> Self { .radians(lhs.radians + rhs.radians) }
    public static func - (lhs: Self, rhs: Self) -> Self { .radians(lhs.radians - rhs.radians) }
    public static func * (lhs: Self, rhs: Double) -> Self { .radians(lhs.radians * rhs) }
    public static func / (lhs: Self, rhs: Double) -> Self { .radians(lhs.radians / rhs) }
    public static func += (lhs: inout Self, rhs: Self) { lhs.radians += rhs.radians }
    public static func -= (lhs: inout Self, rhs: Self) { lhs.radians -= rhs.radians }
    public static func *= (lhs: inout Self, rhs: Double) { lhs.radians *= rhs }
    public static func /= (lhs: inout Self, rhs: Double) { lhs.radians /= rhs }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.radians < rhs.radians }
}

extension EdgeInsets: Animatable {
    public init() { self.init(top: 0, leading: 0, bottom: 0, trailing: 0) }

    public var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
        get { .init(top, .init(leading, .init(bottom, trailing))) }
        set { (top, leading, bottom, trailing) = (newValue.first, newValue.second.first, newValue.second.second.first, newValue.second.second.second) }
    }

    public var magnitude: Double { hypot(hypot(Double(top), Double(bottom)), hypot(Double(leading), Double(trailing))) }
    public mutating func negate() { self = -self }
    public static prefix func - (value: Self) -> Self { value * -1 }
    public static func + (lhs: Self, rhs: Self) -> Self { lhs.adding(rhs) }
    public static func - (lhs: Self, rhs: Self) -> Self { lhs + (-rhs) }
    public static func * (lhs: Self, rhs: Double) -> Self {
        let factor = CGFloat(rhs)
        return Self(top: lhs.top * factor, leading: lhs.leading * factor, bottom: lhs.bottom * factor, trailing: lhs.trailing * factor)
    }
    public static func / (lhs: Self, rhs: Double) -> Self {
        let divisor = CGFloat(rhs)
        return Self(top: lhs.top / divisor, leading: lhs.leading / divisor, bottom: lhs.bottom / divisor, trailing: lhs.trailing / divisor)
    }
    public static func += (lhs: inout Self, rhs: Self) { lhs = lhs + rhs }
    public static func -= (lhs: inout Self, rhs: Self) { lhs = lhs - rhs }
    public static func *= (lhs: inout Self, rhs: Double) { lhs = lhs * rhs }
    public static func /= (lhs: inout Self, rhs: Double) { lhs = lhs / rhs }
}

extension RectangleCornerRadii: Animatable {
    public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(.init(topLeading, bottomLeading), .init(bottomTrailing, topTrailing)) }
        set { (topLeading, bottomLeading, bottomTrailing, topTrailing) = (newValue.first.first, newValue.first.second, newValue.second.first, newValue.second.second) }
    }

    public subscript(corner: Edge.Corner) -> CGFloat {
        get {
            switch corner {
            case .topLeading: topLeading
            case .topTrailing: topTrailing
            case .bottomLeading: bottomLeading
            case .bottomTrailing: bottomTrailing
            }
        }
        set {
            switch corner {
            case .topLeading: topLeading = newValue
            case .topTrailing: topTrailing = newValue
            case .bottomLeading: bottomLeading = newValue
            case .bottomTrailing: bottomTrailing = newValue
            }
        }
    }
}

extension StrokeStyle: Animatable {
    public var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>> {
        get { .init(lineWidth, .init(miterLimit, dashPhase)) }
        set { (lineWidth, miterLimit, dashPhase) = (newValue.first, newValue.second.first, newValue.second.second) }
    }
}

extension Edge.Corner: CustomDebugStringConvertible {
    public var debugDescription: String {
        switch self {
        case .topLeading: "topLeading"
        case .topTrailing: "topTrailing"
        case .bottomLeading: "bottomLeading"
        case .bottomTrailing: "bottomTrailing"
        }
    }

    public struct Set: OptionSet, Hashable, Sendable, CustomDebugStringConvertible {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public init(_ corner: Edge.Corner) { self.init(rawValue: 1 << corner.rawValue) }
        public static let none: Self = []
        public static let topLeading = Self(.topLeading)
        public static let topTrailing = Self(.topTrailing)
        public static let bottomLeading = Self(.bottomLeading)
        public static let bottomTrailing = Self(.bottomTrailing)
        public static let top: Self = [.topLeading, .topTrailing]
        public static let bottom: Self = [.bottomLeading, .bottomTrailing]
        public static let leading: Self = [.topLeading, .bottomLeading]
        public static let trailing: Self = [.topTrailing, .bottomTrailing]
        public static let all: Self = [.top, .bottom]

        @_disfavoredOverload public func contains(_ corner: Edge.Corner) -> Bool {
            contains(Self(corner))
        }

        public var debugDescription: String {
            Edge.Corner.allCases.filter { contains($0) }.debugDescription
        }
    }
}

extension HorizontalEdge {
    public struct Set: OptionSet, Hashable, Sendable {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public init(_ edge: HorizontalEdge) { self.init(rawValue: 1 << edge.rawValue) }
        public static let leading = Self(.leading)
        public static let trailing = Self(.trailing)
        public static let all: Self = [.leading, .trailing]
    }
}

extension Axis: CustomStringConvertible {
    public var description: String { self == .horizontal ? "horizontal" : "vertical" }
}
