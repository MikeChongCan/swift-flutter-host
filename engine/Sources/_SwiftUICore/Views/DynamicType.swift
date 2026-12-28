import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The user's preferred text size. macOS always uses `.large`; other platforms' backends map
/// their system font scale to it, and text styles, `relativeTo:` custom fonts and
/// `@ScaledMetric` values scale with it.
public enum DynamicTypeSize: Hashable, Comparable, CaseIterable, Sendable {
    case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
    case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

    public var isAccessibilitySize: Bool { self >= .accessibility1 }

    /// Scale relative to `.large` (from the body sizes 14 … 53 pt around 17 pt).
    public var _scale: CGFloat {
        switch self {
        case .xSmall: 14.0 / 17
        case .small: 15.0 / 17
        case .medium: 16.0 / 17
        case .large: 1
        case .xLarge: 19.0 / 17
        case .xxLarge: 21.0 / 17
        case .xxxLarge: 23.0 / 17
        case .accessibility1: 28.0 / 17
        case .accessibility2: 33.0 / 17
        case .accessibility3: 40.0 / 17
        case .accessibility4: 47.0 / 17
        case .accessibility5: 53.0 / 17
        }
    }

    /// The size for a platform font scale factor (1 = default).
    public init(fontScale: CGFloat) {
        self = DynamicTypeSize.allCases.min { abs($0._scale - fontScale) < abs($1._scale - fontScale) } ?? .large
    }
}

struct DynamicTypeSizeKey: EnvironmentKey { static let defaultValue = DynamicTypeSize.large }

extension EnvironmentValues {
    public var dynamicTypeSize: DynamicTypeSize {
        get { self[DynamicTypeSizeKey.self] }
        set { self[DynamicTypeSizeKey.self] = newValue }
    }
}

extension View {
    /// Sets the text size of the content.
    public func dynamicTypeSize(_ size: DynamicTypeSize) -> some View {
        environment(\.dynamicTypeSize, size)
    }

    /// Limits the text size of the content to a range.
    public func dynamicTypeSize<T: RangeExpression>(_ range: T) -> some View where T.Bound == DynamicTypeSize {
        transformEnvironment(\.dynamicTypeSize) { size in
            let all = DynamicTypeSize.allCases
            if !range.contains(size), let nearest = all.filter({ range.contains($0) }).min(by: {
                abs(all.firstIndex(of: $0)! - all.firstIndex(of: size)!) < abs(all.firstIndex(of: $1)! - all.firstIndex(of: size)!)
            }) {
                size = nearest
            }
        }
    }
}

/// Measured on iOS 27.3 in increasing content-size order. Preferred fonts use
/// point sizes. Scaling an arbitrary font or distance instead uses the ratio
/// of the style's baseline pitch to its pitch at the standard (.large) size.
@_spi(UIKit) public struct FontScale: Sendable {
    public let points: [CGFloat]
    private let pitch: [CGFloat]

    public static func forStyle(_ style: Font.TextStyle) -> FontScale {
        switch style {
        case .largeTitle:
            return FontScale(points: [31, 32, 33, 34, 36, 38, 40, 44, 48, 52, 56, 60],
                             pitch:  [38, 39, 40, 41, 43, 46, 48, 52, 57, 61, 66, 70])
        case .title:
            return FontScale(points: [25, 26, 27, 28, 30, 32, 34, 38, 43, 48, 53, 58],
                             pitch:  [31, 32, 33, 34, 36, 38, 41, 46, 51, 57, 61, 68])
        case .title2:
            return FontScale(points: [19, 20, 21, 22, 24, 26, 28, 34, 39, 44, 50, 56],
                             pitch:  [24, 25, 26, 28, 30, 32, 34, 41, 47, 52, 59, 66])
        case .title3:
            return FontScale(points: [17, 18, 19, 20, 22, 24, 26, 31, 37, 43, 49, 55],
                             pitch:  [22, 23, 24, 25, 28, 30, 32, 38, 44, 51, 58, 65])
        case .headline:
            return FontScale(points: [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53],
                             pitch:  [19, 20, 21, 22, 24, 26, 29, 34, 40, 48, 51, 62])
        case .body:
            return FontScale(points: [14, 15, 16, 17, 19, 21, 23, 28, 33, 40, 47, 53],
                             pitch:  [19, 20, 21, 22, 24, 26, 29, 34, 40, 48, 56, 62])
        case .callout:
            return FontScale(points: [13, 14, 15, 16, 18, 20, 22, 26, 32, 38, 44, 51],
                             pitch:  [18, 19, 20, 21, 23, 25, 28, 32, 39, 46, 52, 60])
        case .subheadline:
            return FontScale(points: [12, 13, 14, 15, 17, 19, 21, 25, 30, 36, 42, 49],
                             pitch:  [16, 18, 19, 20, 22, 24, 26, 31, 36, 43, 50, 58])
        case .footnote:
            return FontScale(points: [12, 12, 12, 13, 15, 17, 19, 23, 27, 33, 38, 44],
                             pitch:  [16, 16, 16, 18, 20, 22, 24, 29, 33, 40, 46, 52])
        case .caption:
            return FontScale(points: [11, 11, 11, 12, 14, 16, 18, 22, 26, 32, 37, 43],
                             pitch:  [13, 13, 13, 16, 19, 21, 23, 27, 32, 39, 44, 51])
        case .caption2:
            return FontScale(points: [11, 11, 11, 11, 13, 15, 17, 20, 24, 29, 34, 40],
                             pitch:  [13, 13, 13, 13, 18, 20, 22, 25, 29, 35, 41, 48])
        }
    }

    public func scaled(_ value: CGFloat, index: Int) -> CGFloat {
        value * pitch[index] / pitch[3]
    }
}

/// A value that scales with the dynamic type size, like text of `textStyle`.
@propertyWrapper
public struct ScaledMetric<Value: BinaryFloatingPoint>: DynamicProperty {
    let base: Value
    let textStyle: Font.TextStyle
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.displayScale) private var displayScale

    public init(wrappedValue: Value, relativeTo textStyle: Font.TextStyle) {
        self.base = wrappedValue
        self.textStyle = textStyle
    }

    public init(wrappedValue: Value) {
        self.init(wrappedValue: wrappedValue, relativeTo: .body)
    }

    public var wrappedValue: Value {
        // Integral point values already align on every native iPhone scale.
        // Keep them unchanged at the standard size on fractional-density
        // displays too, so a unit multiplier stays 1 instead of 4/3.5.
        if size == .large && base.rounded() == base { return base }
        let index = DynamicTypeSize.allCases.firstIndex(of: size)!
        let scaled = FontScale.forStyle(textStyle).scaled(CGFloat(base), index: index)
        let pixels = displayScale > 0 ? displayScale : 1
        // SwiftUI rounds even at the standard size, then converts whole pixels to points.
        return Value((scaled * pixels).rounded() * (1 / pixels))
    }
}
