import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

public enum UIUserInterfaceStyle: Int, Sendable { case unspecified, light, dark }
public enum UITraitEnvironmentLayoutDirection: Int, Sendable { case unspecified = -1, leftToRight, rightToLeft }

/// What a dynamic colour is asked with.
public final class UITraitCollection: NSObject, Sendable {
    public let userInterfaceStyle: UIUserInterfaceStyle
    public let displayScale: CGFloat
    public let preferredContentSizeCategory: UIContentSizeCategory
    public let layoutDirection: UITraitEnvironmentLayoutDirection

    @TaskLocal private static var chosenTraits: UITraitCollection?

    public static var current: UITraitCollection {
        chosenTraits ?? onMainActor { UITraitCollection(environment: ViewGraph._live.last?._environment ?? EnvironmentValues()) }
    }

    public func performAsCurrent(_ actions: () -> Void) { withTraits(actions) }

    func withTraits<Value>(_ action: () -> Value) -> Value {
        Self.$chosenTraits.withValue(self, operation: action)
    }

    public init(userInterfaceStyle: UIUserInterfaceStyle) {
        self.userInterfaceStyle = userInterfaceStyle
        displayScale = 0
        preferredContentSizeCategory = .unspecified
        layoutDirection = .unspecified
    }

    public init(displayScale: CGFloat) {
        userInterfaceStyle = .unspecified
        self.displayScale = displayScale
        preferredContentSizeCategory = .unspecified
        layoutDirection = .unspecified
    }

    public init(preferredContentSizeCategory: UIContentSizeCategory) {
        userInterfaceStyle = .unspecified
        displayScale = 0
        self.preferredContentSizeCategory = preferredContentSizeCategory
        layoutDirection = .unspecified
    }

    public init(layoutDirection: UITraitEnvironmentLayoutDirection) {
        userInterfaceStyle = .unspecified
        displayScale = 0
        preferredContentSizeCategory = .unspecified
        self.layoutDirection = layoutDirection
    }

    /// Later specified values take precedence.
    public init(traitsFrom traits: [UITraitCollection]) {
        userInterfaceStyle = traits.last { $0.userInterfaceStyle != .unspecified }?.userInterfaceStyle ?? .unspecified
        displayScale = traits.last { $0.displayScale != 0 }?.displayScale ?? 0
        preferredContentSizeCategory = traits.last { $0.preferredContentSizeCategory != .unspecified }?.preferredContentSizeCategory ?? .unspecified
        layoutDirection = traits.last { $0.layoutDirection != .unspecified }?.layoutDirection ?? .unspecified
    }
    convenience init(environment: EnvironmentValues) {
        self.init(traitsFrom: [
            UITraitCollection(userInterfaceStyle: environment.colorScheme == .dark ? .dark : .light),
            UITraitCollection(displayScale: environment.displayScale),
            UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(environment.dynamicTypeSize)),
            UITraitCollection(layoutDirection: environment.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight)
        ])
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? UITraitCollection else { return false }
        return userInterfaceStyle == other.userInterfaceStyle && displayScale == other.displayScale
            && preferredContentSizeCategory == other.preferredContentSizeCategory && layoutDirection == other.layoutDirection
    }

    public override var hash: Int {
        userInterfaceStyle.rawValue.hashValue ^ displayScale.hashValue ^ preferredContentSizeCategory.hashValue ^ layoutDirection.rawValue.hashValue
    }

}

/// A colour with a light and a dark value. UIKit's other traits (raised surfaces, higher contrast) do not change it.
open class UIColor: NSObject, @unchecked Sendable {
    let color: Color

    init(color: Color) { self.color = color }

    public convenience init(white: CGFloat, alpha: CGFloat) {
        self.init(red: white, green: white, blue: white, alpha: alpha)
    }

    /// Clamped to sRGB, unlike Apple's.
    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) {
        func part(_ value: CGFloat) -> Double { Double(min(max(value, 0), 1)) }
        color = Color(red: part(red), green: part(green), blue: part(blue), opacity: part(alpha))
    }

    public convenience init(cgColor: CGColor) {
        self.init(color: Color(uikitCGColor: cgColor) ?? .clear)
    }

    public var cgColor: CGColor {
        var environment = EnvironmentValues()
        environment.colorScheme = UITraitCollection.current.userInterfaceStyle == .dark ? .dark : .light
        let resolved = color.resolve(in: environment)
        return CGColor(srgbRed: CGFloat(resolved.red), green: CGFloat(resolved.green),
                       blue: CGFloat(resolved.blue), alpha: CGFloat(resolved.opacity))
    }

    /// Asks `dynamicProvider` once for light and once for dark, now and not each time the colour is shown.
    public init(dynamicProvider: @escaping (UITraitCollection) -> UIColor) {
        func value(_ style: UIUserInterfaceStyle) -> Color {
            let traits = UITraitCollection(userInterfaceStyle: style)
            return dynamicProvider(traits).resolvedColor(with: traits).color
        }
        color = Color(light: value(.light), dark: value(.dark))
    }

    open func resolvedColor(with traitCollection: UITraitCollection) -> UIColor {
        var environment = EnvironmentValues()
        environment.colorScheme = traitCollection.userInterfaceStyle == .dark ? .dark : .light
        return UIColor(color: Color(color.resolve(in: environment)))
    }

    open override func isEqual(_ object: Any?) -> Bool { (object as? UIColor)?.color == color }
    open override var hash: Int { color.hashValue }
}

extension Color {
    public init(uiColor: UIColor) { self = uiColor.color }
    public init(_ color: UIColor) { self = color.color }
}

/// Measured on iOS 27.3 (iPhone, not raised, normal contrast).
extension UIColor {
    private convenience init(_ light: Int, _ lightAlpha: Float = 1, dark: Int, _ darkAlpha: Float = 1) {
        func value(_ hex: Int, _ alpha: Float) -> Color.Resolved {
            Color.Resolved(red: Float(hex >> 16 & 255) / 255, green: Float(hex >> 8 & 255) / 255, blue: Float(hex & 255) / 255, opacity: alpha)
        }
        self.init(color: Color(_light: value(light, lightAlpha), dark: value(dark, darkAlpha)))
    }

    public static let clear = UIColor(color: .clear)
    public static let white = UIColor(white: 1, alpha: 1)
    public static let black = UIColor(white: 0, alpha: 1)
    public static let gray = UIColor(white: 0.5, alpha: 1)
    public static let lightGray = UIColor(white: 2 / 3, alpha: 1)
    public static let darkGray = UIColor(white: 1 / 3, alpha: 1)
    public static let red = UIColor(red: 1, green: 0, blue: 0, alpha: 1)
    public static let green = UIColor(red: 0, green: 1, blue: 0, alpha: 1)
    public static let blue = UIColor(red: 0, green: 0, blue: 1, alpha: 1)
    public static let cyan = UIColor(red: 0, green: 1, blue: 1, alpha: 1)
    public static let magenta = UIColor(red: 1, green: 0, blue: 1, alpha: 1)
    public static let yellow = UIColor(red: 1, green: 1, blue: 0, alpha: 1)
    public static let orange = UIColor(red: 1, green: 0.5, blue: 0, alpha: 1)
    public static let purple = UIColor(red: 0.5, green: 0, blue: 0.5, alpha: 1)
    public static let brown = UIColor(red: 0.6, green: 0.4, blue: 0.2, alpha: 1)
    public static let darkText = UIColor.black
    public static let lightText = UIColor(white: 1, alpha: 0.6)
    public static let tintColor = UIColor.systemBlue

    public static let label = UIColor(0x000000, dark: 0xFFFFFF)
    public static let secondaryLabel = UIColor(0x3C3C43, 0.6, dark: 0xEBEBF5, 0.6)
    public static let tertiaryLabel = UIColor(0x3C3C43, 76 / 255, dark: 0xEBEBF5, 76 / 255)
    public static let quaternaryLabel = UIColor(0x3C3C43, 45 / 255, dark: 0xEBEBF5, 40 / 255)
    public static let placeholderText = UIColor(0x3C3C43, 76 / 255, dark: 0xEBEBF5, 76 / 255)
    public static let link = UIColor(0x007AFF, dark: 0x0984FF)
    public static let separator = UIColor(0x3C3C43, 0.12, dark: 0x545458, 0.5)
    public static let opaqueSeparator = UIColor(0xE7E7E8, dark: 0x2A2A2C)

    public static let systemBackground = UIColor(0xFFFFFF, dark: 0x000000)
    public static let secondarySystemBackground = UIColor(0xF2F2F7, dark: 0x1C1C1E)
    public static let tertiarySystemBackground = UIColor(0xFFFFFF, dark: 0x2C2C2E)
    public static let systemGroupedBackground = UIColor(0xF2F2F7, dark: 0x000000)
    public static let secondarySystemGroupedBackground = UIColor(0xFFFFFF, dark: 0x1C1C1E)
    public static let tertiarySystemGroupedBackground = UIColor(0xF2F2F7, dark: 0x2C2C2E)

    public static let systemFill = UIColor(0x787880, 0.2, dark: 0x787880, 0.36)
    public static let secondarySystemFill = UIColor(0x787880, 0.16, dark: 0x787880, 0.32)
    public static let tertiarySystemFill = UIColor(0x767680, 0.12, dark: 0x767680, 0.24)
    public static let quaternarySystemFill = UIColor(0x747480, 0.08, dark: 0x767680, 0.18)

    public static let systemRed = UIColor(0xFF383C, dark: 0xFF4245)
    public static let systemOrange = UIColor(0xFF8D28, dark: 0xFF9230)
    public static let systemYellow = UIColor(0xFFCC00, dark: 0xFFD600)
    public static let systemGreen = UIColor(0x34C759, dark: 0x30D158)
    public static let systemMint = UIColor(0x00C8B3, dark: 0x00DAC3)
    public static let systemTeal = UIColor(0x00C3D0, dark: 0x00D2E0)
    public static let systemCyan = UIColor(0x00C0E8, dark: 0x3CD3FE)
    public static let systemBlue = UIColor(0x0088FF, dark: 0x0091FF)
    public static let systemIndigo = UIColor(0x6155F5, dark: 0x6D7CFF)
    public static let systemPurple = UIColor(0xCB30E0, dark: 0xDB34F2)
    public static let systemPink = UIColor(0xFF2D55, dark: 0xFF375F)
    public static let systemBrown = UIColor(0xAC7F5E, dark: 0xB78A66)
    public static let systemGray = UIColor(0x8E8E93, dark: 0x8E8E93)
    public static let systemGray2 = UIColor(0xAEAEB2, dark: 0x636366)
    public static let systemGray3 = UIColor(0xC7C7CC, dark: 0x48484A)
    public static let systemGray4 = UIColor(0xD1D1D6, dark: 0x3A3A3C)
    public static let systemGray5 = UIColor(0xE5E5EA, dark: 0x2C2C2E)
    public static let systemGray6 = UIColor(0xF2F2F7, dark: 0x1C1C1E)
}
