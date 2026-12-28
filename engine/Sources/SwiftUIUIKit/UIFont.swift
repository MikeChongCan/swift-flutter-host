import Foundation
import _SwiftUICore

// AAT feature and selector identifiers for the first stylistic set.
public let kStylisticAlternativesType = 35
public let kStylisticAltOneOnSelector = 2
public let kStylisticAltOneOffSelector = 3

public final class UIFontDescriptor: NSObject, Sendable {
    public enum AttributeName: Sendable { case featureSettings }
    public enum FeatureKey: Sendable { case type, selector }

    fileprivate struct Face: Hashable, Sendable {
        var weight: UIFont.Weight = .regular
        var design: Font.Design = .default
        var italic = false
        var tabularDigits = false
        var stylisticSetOne = false
    }

    public let pointSize: CGFloat
    fileprivate let face: Face

    fileprivate init(size: CGFloat, face: Face) {
        pointSize = size
        self.face = face
    }

    public func addingAttributes(_ attributes: [AttributeName: Any]) -> UIFontDescriptor {
        guard let settings = attributes[.featureSettings] else { return self }
        guard let values = settings as? [[FeatureKey: Any]] else {
            note("UIFontDescriptor.featureSettings")
            return self
        }
        var updated = face
        updated.stylisticSetOne = false
        for setting in values {
            guard setting[.type] as? Int == kStylisticAlternativesType,
                  let selector = setting[.selector] as? Int,
                  selector == kStylisticAltOneOnSelector || selector == kStylisticAltOneOffSelector else {
                note("UIFontDescriptor.featureSettings")
                continue
            }
            updated.stylisticSetOne = selector == kStylisticAltOneOnSelector
        }
        return UIFontDescriptor(size: pointSize, face: updated)
    }

    public func withSize(_ size: CGFloat) -> UIFontDescriptor { UIFontDescriptor(size: size, face: face) }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? UIFontDescriptor else { return false }
        return pointSize == other.pointSize && face == other.face
    }
    public override var hash: Int { pointSize.hashValue ^ face.hashValue }
}

public final class UIFont: NSObject, Sendable {
    public struct Weight: RawRepresentable, Hashable, Sendable {
        public let rawValue: CGFloat
        public init(rawValue: CGFloat) { self.rawValue = rawValue }
        private init(_ weight: Font.Weight) { rawValue = CGFloat(weight.value) }
        public static let ultraLight = Weight(.ultraLight)
        public static let thin = Weight(.thin)
        public static let light = Weight(.light)
        public static let regular = Weight(.regular)
        public static let medium = Weight(.medium)
        public static let semibold = Weight(.semibold)
        public static let bold = Weight(.bold)
        public static let heavy = Weight(.heavy)
        public static let black = Weight(.black)
    }

    public let fontDescriptor: UIFontDescriptor
    public var pointSize: CGFloat { fontDescriptor.pointSize }

    public init(descriptor: UIFontDescriptor, size: CGFloat) {
        fontDescriptor = size == 0 || size == descriptor.pointSize ? descriptor : descriptor.withSize(size)
    }

    private convenience init(size: CGFloat, face: UIFontDescriptor.Face) {
        self.init(descriptor: UIFontDescriptor(size: size, face: face), size: size)
    }

    public func withSize(_ size: CGFloat) -> UIFont { UIFont(descriptor: fontDescriptor, size: size) }
    public override func isEqual(_ object: Any?) -> Bool { (object as? UIFont)?.fontDescriptor == fontDescriptor }
    public override var hash: Int { fontDescriptor.hash }

    public static func systemFont(ofSize size: CGFloat) -> UIFont { systemFont(ofSize: size, weight: .regular) }

    public static func systemFont(ofSize size: CGFloat, weight: Weight) -> UIFont {
        UIFont(size: size, face: .init(weight: weight))
    }

    public static func boldSystemFont(ofSize size: CGFloat) -> UIFont { systemFont(ofSize: size, weight: .bold) }

    public static func italicSystemFont(ofSize size: CGFloat) -> UIFont {
        UIFont(size: size, face: .init(italic: true))
    }

    public static func monospacedSystemFont(ofSize size: CGFloat, weight: Weight) -> UIFont {
        UIFont(size: size, face: .init(weight: weight, design: .monospaced))
    }

    public static func monospacedDigitSystemFont(ofSize size: CGFloat, weight: Weight) -> UIFont {
        UIFont(size: size, face: .init(weight: weight, tabularDigits: true))
    }
}

extension Font {
    public init(_ font: UIFont) {
        let face = font.fontDescriptor.face
        self = .system(size: font.pointSize, weight: Weight(value: Double(face.weight.rawValue)), design: face.design)
        if face.italic { self = italic() }
        if face.tabularDigits { self = monospacedDigit() }
        if face.stylisticSetOne { self = stylisticSetOne() }
    }
}

extension UIFont {
    // System face measurements in 2048 units per em. These remain available
    // before the first window and do not include rounding to display pixels.
    public var ascender: CGFloat { pointSize * 1950 / 2048 }
    public var descender: CGFloat { -pointSize * 494 / 2048 }
    public var leading: CGFloat { 0 }
    public var lineHeight: CGFloat { ascender - descender }
    public var capHeight: CGFloat { pointSize * 1443 / 2048 }
    public var xHeight: CGFloat {
        if fontDescriptor.face.design == .monospaced { return pointSize * 1083 / 2048 }
        // Optical sizes 17...28, measured at regular and bold. Interpolate
        // fractional sizes and intermediate weights between the samples.
        guard pointSize.isFinite else { return 0 }
        let regular: [CGFloat] = [1078, 1076, 1075, 1069, 1063, 1058, 1052, 1047, 1045, 1043, 1042, 1040]
        let bold: [CGFloat] = [1093, 1091, 1090, 1085, 1080, 1076, 1071, 1066, 1065, 1063, 1062, 1060]
        let offset = min(max(17, pointSize), 28) - 17
        let lower = Int(offset), upper = min(lower + 1, regular.count - 1)
        let weight = min(max(0, fontDescriptor.face.weight.rawValue / Weight.bold.rawValue), 1)
        func units(_ index: Int) -> CGFloat { regular[index] + (bold[index] - regular[index]) * weight }
        let height = units(lower) + (units(upper) - units(lower)) * (offset - CGFloat(lower))
        return pointSize * height / 2048
    }
}
