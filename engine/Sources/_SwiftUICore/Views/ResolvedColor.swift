import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Extended sRGB keeps the sign of out-of-gamut components and permits values above one.
private func linear(_ component: Float) -> Float {
    let value = abs(component)
    let result = value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    return component < 0 ? -result : result
}

private func gamma(_ component: Float) -> Float {
    let value = abs(component)
    let result = value <= 0.0031308 ? value * 12.92 : 1.055 * pow(value, 1 / 2.4) - 0.055
    return component < 0 ? -result : result
}

extension Color.Resolved: Animatable, CustomStringConvertible {
    public init(colorSpace: Color.RGBColorSpace, red: Float, green: Float, blue: Float, opacity: Float = 1) {
        switch colorSpace {
        case .sRGB: self.init(red: red, green: green, blue: blue, opacity: opacity)
        case .sRGBLinear: self.init(red: gamma(red), green: gamma(green), blue: gamma(blue), opacity: opacity)
        case .displayP3:
            let r = linear(red), g = linear(green), b = linear(blue)
            self.init(colorSpace: .sRGBLinear, red: 1.22494 * r - 0.22494 * g, green: -0.042057 * r + 1.042057 * g,
                      blue: -0.019638 * r - 0.078636 * g + 1.098274 * b, opacity: opacity)
        }
    }

    public var linearRed: Float {
        get { linear(red) }
        set { red = gamma(newValue) }
    }
    public var linearGreen: Float {
        get { linear(green) }
        set { green = gamma(newValue) }
    }
    public var linearBlue: Float {
        get { linear(blue) }
        set { blue = gamma(newValue) }
    }

    public var animatableData: AnimatablePair<Float, AnimatablePair<Float, AnimatablePair<Float, Float>>> {
        get { .init(linearRed, .init(linearGreen, .init(linearBlue, opacity))) }
        set {
            linearRed = newValue.first
            linearGreen = newValue.second.first
            linearBlue = newValue.second.second.first
            opacity = newValue.second.second.second
        }
    }

    public var description: String { "sRGB(\(red), \(green), \(blue), \(opacity))" }

    #if canImport(CoreGraphics)
    public var cgColor: CGColor {
        let components = [CGFloat(red), CGFloat(green), CGFloat(blue), CGFloat(opacity)]
        if let space = CGColorSpace(name: CGColorSpace.extendedSRGB),
           let color = CGColor(colorSpace: space, components: components) { return color }
        return _noteUnsupported(CGColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(opacity)),
                                true, "Color.Resolved: extended sRGB unavailable")
    }
    #endif
}

extension Color {
    #if canImport(CoreGraphics)
    public init(cgColor: CGColor) {
        #if canImport(ObjectiveC)
        if let space = CGColorSpace(name: CGColorSpace.extendedSRGB),
           let components = cgColor.converted(to: space, intent: .defaultIntent, options: nil)?.components, components.count == 4 {
            self.init(red: components[0], green: components[1], blue: components[2], opacity: components[3])
            return
        }
        #else
        if let components = cgColor.components, components.count == 4 {
            let name = cgColor.colorSpace?.name
            let linear = name == CGColorSpace.linearSRGB || name == CGColorSpace.extendedLinearSRGB || name == CGColorSpace.genericRGBLinear
            let space: RGBColorSpace = linear ? .sRGBLinear : name == CGColorSpace.displayP3 ? .displayP3 : .sRGB
            self.init(Resolved(colorSpace: space, red: Float(components[0]), green: Float(components[1]), blue: Float(components[2]), opacity: Float(components[3])))
            return
        }
        if let components = cgColor.components, components.count == 2 {
            self.init(cgColor.colorSpace?.name == CGColorSpace.linearGray ? .sRGBLinear : .sRGB,
                      white: Double(components[0]), opacity: Double(components[1]))
            return
        }
        #endif
        self = _noteUnsupported(.clear, true, "Color.init(cgColor:): unsupported color space")
    }
    #endif

    public struct ResolvedHDR: Hashable, Sendable, Codable, CustomStringConvertible {
        var color: Resolved
        public var headroom: Float?

        public init(_ color: Resolved, headroom: Float? = nil) {
            self.color = color
            self.headroom = headroom
        }

        public var red: Float { get { color.red } set { color.red = newValue } }
        public var green: Float { get { color.green } set { color.green = newValue } }
        public var blue: Float { get { color.blue } set { color.blue = newValue } }
        public var opacity: Float { get { color.opacity } set { color.opacity = newValue } }
        public var linearRed: Float { get { color.linearRed } set { color.linearRed = newValue } }
        public var linearGreen: Float { get { color.linearGreen } set { color.linearGreen = newValue } }
        public var linearBlue: Float { get { color.linearBlue } set { color.linearBlue = newValue } }

        public var description: String { "\(color), headroom: \(String(describing: headroom))" }
    }

    public func exposureAdjust(_ stops: Double) -> Color { Color(storage: .exposure(storage, stops)) }
    public func headroom(_ headroom: Double?) -> Color { Color(storage: .headroom(storage, headroom.map(Float.init))) }
    public func resolveHDR(in environment: EnvironmentValues) -> ResolvedHDR { Self.resolveHDR(storage, environment) }

    static func resolveHDR(_ storage: Storage, _ environment: EnvironmentValues) -> ResolvedHDR {
        switch storage {
        case let .headroom(base, headroom):
            var value = resolveHDR(base, environment)
            value.headroom = headroom
            return value
        case let .exposure(base, stops):
            var value = resolveHDR(base, environment)
            let factor = Float(exp2(stops))
            value.linearRed *= factor
            value.linearGreen *= factor
            value.linearBlue *= factor
            value.headroom = max(1, (value.headroom ?? 1) * factor)
            return value
        case let .opacity(base, amount):
            var value = resolveHDR(base, environment)
            value.opacity *= Float(amount)
            return value
        case let .mix(a, b, fraction):
            let first = resolveHDR(a, environment), second = resolveHDR(b, environment)
            let headroom = first.headroom == nil && second.headroom == nil ? nil : max(first.headroom ?? 1, second.headroom ?? 1)
            return ResolvedHDR(.interpolate(first.color, second.color, fraction), headroom: headroom)
        default: return ResolvedHDR(Color(storage: storage).resolve(in: environment))
        }
    }
}

extension Color.ResolvedHDR: Animatable {
    public var animatableData: AnimatablePair<Color.Resolved.AnimatableData, Float> {
        get { .init(color.animatableData, headroom ?? 1) }
        set {
            color.animatableData = newValue.first
            if headroom != nil || newValue.second != 1 { headroom = newValue.second }
        }
    }
}
