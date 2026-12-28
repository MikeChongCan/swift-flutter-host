import Foundation
@_spi(UIKit) import _SwiftUICore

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
        let size = FontScale.forUIKitStyle(style).points[FontScale.index(traits)]
        return systemFont(ofSize: size, weight: style == .headline ? .semibold : .regular)
    }
}

private extension FontScale {
    static func forUIKitStyle(_ style: UIFont.TextStyle) -> FontScale {
        switch style {
        case .largeTitle: return forStyle(.largeTitle)
        case .title1: return forStyle(.title)
        case .title2: return forStyle(.title2)
        case .title3: return forStyle(.title3)
        case .headline: return forStyle(.headline)
        case .body: return forStyle(.body)
        case .callout: return forStyle(.callout)
        case .subheadline: return forStyle(.subheadline)
        case .footnote: return forStyle(.footnote)
        case .caption1: return forStyle(.caption)
        case .caption2: return forStyle(.caption2)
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
        scaled(value, index: Self.index(traits))
    }
}

public final class UIFontMetrics: NSObject, Sendable {
    public static let `default` = UIFontMetrics(forTextStyle: .body)
    private let scale: FontScale

    public init(forTextStyle style: UIFont.TextStyle) { scale = FontScale.forUIKitStyle(style) }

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
