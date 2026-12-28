import Foundation
import _SwiftUICore

public struct UIContentSizeCategory: RawRepresentable, Hashable, Comparable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public init(_ size: DynamicTypeSize) {
        self = Self.categories[DynamicTypeSize.allCases.firstIndex(of: size)!]
    }

    public static let unspecified = Self(rawValue: "UICTContentSizeCategoryUnspecified")
    public static let extraSmall = Self(rawValue: "UICTContentSizeCategoryXS")
    public static let small = Self(rawValue: "UICTContentSizeCategoryS")
    public static let medium = Self(rawValue: "UICTContentSizeCategoryM")
    public static let large = Self(rawValue: "UICTContentSizeCategoryL")
    public static let extraLarge = Self(rawValue: "UICTContentSizeCategoryXL")
    public static let extraExtraLarge = Self(rawValue: "UICTContentSizeCategoryXXL")
    public static let extraExtraExtraLarge = Self(rawValue: "UICTContentSizeCategoryXXXL")
    public static let accessibilityMedium = Self(rawValue: "UICTContentSizeCategoryAccessibilityM")
    public static let accessibilityLarge = Self(rawValue: "UICTContentSizeCategoryAccessibilityL")
    public static let accessibilityExtraLarge = Self(rawValue: "UICTContentSizeCategoryAccessibilityXL")
    public static let accessibilityExtraExtraLarge = Self(rawValue: "UICTContentSizeCategoryAccessibilityXXL")
    public static let accessibilityExtraExtraExtraLarge = Self(rawValue: "UICTContentSizeCategoryAccessibilityXXXL")

    fileprivate static let categories: [Self] = [
        .extraSmall, .small, .medium, .large, .extraLarge, .extraExtraLarge, .extraExtraExtraLarge,
        .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge,
        .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge
    ]

    public var isAccessibilityCategory: Bool { self >= .accessibilityMedium }
    public static func < (lhs: Self, rhs: Self) -> Bool {
        let left = categories.firstIndex(of: lhs), right = categories.firstIndex(of: rhs)
        if left == right { return lhs.rawValue < rhs.rawValue }
        return (left ?? -1) < (right ?? -1)
    }
}

extension UIApplication {
    public var preferredContentSizeCategory: UIContentSizeCategory {
        UIContentSizeCategory(ViewGraph._live.last?._environment.dynamicTypeSize ?? .large)
    }
}

extension UIFont {
    public struct TextStyle: RawRepresentable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }

        public static let largeTitle = Self(rawValue: "UICTFontTextStyleTitle0")
        public static let title1 = Self(rawValue: "UICTFontTextStyleTitle1")
        public static let title2 = Self(rawValue: "UICTFontTextStyleTitle2")
        public static let title3 = Self(rawValue: "UICTFontTextStyleTitle3")
        public static let headline = Self(rawValue: "UICTFontTextStyleHeadline")
        public static let body = Self(rawValue: "UICTFontTextStyleBody")
        public static let callout = Self(rawValue: "UICTFontTextStyleCallout")
        public static let subheadline = Self(rawValue: "UICTFontTextStyleSubhead")
        public static let footnote = Self(rawValue: "UICTFontTextStyleFootnote")
        public static let caption1 = Self(rawValue: "UICTFontTextStyleCaption1")
        public static let caption2 = Self(rawValue: "UICTFontTextStyleCaption2")
    }

    public static func preferredFont(forTextStyle style: TextStyle) -> UIFont {
        preferredFont(forTextStyle: style, compatibleWith: nil)
    }

    public static func preferredFont(forTextStyle style: TextStyle, compatibleWith traits: UITraitCollection?) -> UIFont {
        let size = FontScale.forStyle(style).points[FontScale.index(traits)]
        return systemFont(ofSize: size, weight: style == .headline ? .semibold : .regular)
    }
}

/// Measured on iOS 27.3 in increasing content-size order. Preferred fonts use
/// point sizes. Scaling an arbitrary font or distance instead uses the ratio
/// of the style's baseline pitch to its pitch at the standard (.large) size.
private struct FontScale: Sendable {
    let points: [CGFloat]
    let pitch: [CGFloat]

    static func forStyle(_ style: UIFont.TextStyle) -> FontScale {
        switch style {
        case .largeTitle:
            return FontScale(points: [31, 32, 33, 34, 36, 38, 40, 44, 48, 52, 56, 60],
                             pitch:  [38, 39, 40, 41, 43, 46, 48, 52, 57, 61, 66, 70])
        case .title1:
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
        case .caption1:
            return FontScale(points: [11, 11, 11, 12, 14, 16, 18, 22, 26, 32, 37, 43],
                             pitch:  [13, 13, 13, 16, 19, 21, 23, 27, 32, 39, 44, 51])
        case .caption2:
            return FontScale(points: [11, 11, 11, 11, 13, 15, 17, 20, 24, 29, 34, 40],
                             pitch:  [13, 13, 13, 13, 18, 20, 22, 25, 29, 35, 41, 48])
        default:
            note("UIFont.TextStyle")
            return forStyle(.body)
        }
    }

    static func index(_ traits: UITraitCollection?) -> Int {
        let category = traits?.preferredContentSizeCategory ?? .unspecified
        if category != .unspecified {
            if let index = UIContentSizeCategory.categories.firstIndex(of: category) { return index }
            note("UIContentSizeCategory")
        }
        guard Thread.isMainThread else {
            note("UIFont preferred content size off main thread")
            return 3
        }
        return onMainActor {
            UIContentSizeCategory.categories.firstIndex(of: UIApplication.shared.preferredContentSizeCategory) ?? 3
        }
    }

    func scaled(_ value: CGFloat, _ traits: UITraitCollection?) -> CGFloat {
        value * pitch[Self.index(traits)] / pitch[3]
    }
}

public final class UIFontMetrics: NSObject, Sendable {
    public static let `default` = UIFontMetrics(forTextStyle: .body)
    private let scale: FontScale

    public init(forTextStyle style: UIFont.TextStyle) { scale = FontScale.forStyle(style) }

    public func scaledFont(for font: UIFont) -> UIFont { scaledFont(for: font, compatibleWith: nil) }

    public func scaledFont(for font: UIFont, compatibleWith traits: UITraitCollection?) -> UIFont {
        scaledFont(for: font, maximumPointSize: .greatestFiniteMagnitude, compatibleWith: traits)
    }

    public func scaledFont(for font: UIFont, maximumPointSize: CGFloat) -> UIFont {
        scaledFont(for: font, maximumPointSize: maximumPointSize, compatibleWith: nil)
    }

    public func scaledFont(for font: UIFont, maximumPointSize: CGFloat, compatibleWith traits: UITraitCollection?) -> UIFont {
        let scaled = scale.scaled(font.pointSize, traits).rounded()
        return font.withSize(min(scaled, maximumPointSize))
    }

    public func scaledValue(for value: CGFloat) -> CGFloat { scaledValue(for: value, compatibleWith: nil) }

    public func scaledValue(for value: CGFloat, compatibleWith traits: UITraitCollection?) -> CGFloat {
        let displayScale = traits?.displayScale ?? 0
        let pixels: CGFloat = displayScale > 0 ? displayScale :
            (Thread.isMainThread ? onMainActor { ViewGraph._live.last?._environment.displayScale ?? 3 } : 3)
        let scaled = scale.scaled(value, traits)
        return (scaled * pixels).rounded() / pixels
    }
}
