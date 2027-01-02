import Foundation

extension GraphicsContext {
    /// Canvas uses the Core Graphics numbering, including Porter-Duff modes
    /// that are not available on ordinary views.
    public struct BlendMode: RawRepresentable, Equatable, Sendable {
        public let rawValue: Int32
        public init(rawValue: Int32) { self.rawValue = rawValue }

        public static let normal = Self(rawValue: 0)
        public static let multiply = Self(rawValue: 1)
        public static let screen = Self(rawValue: 2)
        public static let overlay = Self(rawValue: 3)
        public static let darken = Self(rawValue: 4)
        public static let lighten = Self(rawValue: 5)
        public static let colorDodge = Self(rawValue: 6)
        public static let colorBurn = Self(rawValue: 7)
        public static let softLight = Self(rawValue: 8)
        public static let hardLight = Self(rawValue: 9)
        public static let difference = Self(rawValue: 10)
        public static let exclusion = Self(rawValue: 11)
        public static let hue = Self(rawValue: 12)
        public static let saturation = Self(rawValue: 13)
        public static let color = Self(rawValue: 14)
        public static let luminosity = Self(rawValue: 15)
        public static let clear = Self(rawValue: 16)
        public static let copy = Self(rawValue: 17)
        public static let sourceIn = Self(rawValue: 18)
        public static let sourceOut = Self(rawValue: 19)
        public static let sourceAtop = Self(rawValue: 20)
        public static let destinationOver = Self(rawValue: 21)
        public static let destinationIn = Self(rawValue: 22)
        public static let destinationOut = Self(rawValue: 23)
        public static let destinationAtop = Self(rawValue: 24)
        public static let xor = Self(rawValue: 25)
        public static let plusDarker = Self(rawValue: 26)
        public static let plusLighter = Self(rawValue: 27)

        private static let modes: [_SwiftUICore.BlendMode?] = [
            .normal, .multiply, .screen, .overlay, .darken, .lighten, .colorDodge, .colorBurn,
            .softLight, .hardLight, .difference, .exclusion, .hue, .saturation, .color, .luminosity,
            nil, nil, nil, nil, .sourceAtop, .destinationOver, nil, .destinationOut, nil, nil, .plusDarker, .plusLighter
        ]

        var drawingMode: _SwiftUICore.BlendMode {
            let index = Int(rawValue)
            guard Self.modes.indices.contains(index), let mode = Self.modes[index] else {
                UnsupportedNotes.shared.add("GraphicsContext: unsupported blend mode \(rawValue)")
                return .normal
            }
            return mode
        }
    }
}

extension GraphicsContext.Filter {
    public static func brightness(_ amount: Double) -> Self {
        var m = ColorMatrix()
        m.r5 = Float(amount)
        m.g5 = m.r5
        m.b5 = m.r5
        return .colorMatrix(m)
    }

    public static func contrast(_ amount: Double) -> Self {
        var m = ColorMatrix()
        m.r1 = Float(amount)
        m.g2 = m.r1
        m.b3 = m.r1
        m.r5 = (1 - m.r1) / 2
        m.g5 = m.r5
        m.b5 = m.r5
        return .colorMatrix(m)
    }

    public static func colorInvert(_ amount: Double = 1) -> Self { .contrast(1 - 2 * amount) }

    public static func saturation(_ amount: Double) -> Self {
        let s = Float(amount)
        var m = ColorMatrix()
        let r = (1 - s) * 0.2126, g = (1 - s) * 0.7152, b = (1 - s) * 0.0722
        (m.r1, m.r2, m.r3) = (r + s, g, b)
        (m.g1, m.g2, m.g3) = (r, g + s, b)
        (m.b1, m.b2, m.b3) = (r, g, b + s)
        return .colorMatrix(m)
    }

    public static func grayscale(_ amount: Double) -> Self { .saturation(1 - amount) }

    public static func hueRotation(_ angle: Angle) -> Self {
        // Hue rotation about the luminance axis (SVG feColorMatrix).
        let c = Float(cos(angle.radians)), s = Float(sin(angle.radians))
        var m = ColorMatrix()
        m.r1 = 0.213 + 0.787 * c - 0.213 * s
        m.r2 = 0.715 - 0.715 * c - 0.715 * s
        m.r3 = 0.072 - 0.072 * c + 0.928 * s
        m.g1 = 0.213 - 0.213 * c + 0.143 * s
        m.g2 = 0.715 + 0.285 * c + 0.140 * s
        m.g3 = 0.072 - 0.072 * c - 0.283 * s
        m.b1 = 0.213 - 0.213 * c - 0.787 * s
        m.b2 = 0.715 - 0.715 * c + 0.715 * s
        m.b3 = 0.072 + 0.928 * c + 0.072 * s
        return .colorMatrix(m)
    }

    public static var luminanceToAlpha: Self {
        var m = ColorMatrix()
        (m.r1, m.g2, m.b3, m.a4) = (0, 0, 0, 0)
        (m.a1, m.a2, m.a3) = (0.2126, 0.7152, 0.0722)
        return .colorMatrix(m, isPremultiplied: true)
    }

    public static func colorMultiply(_ color: Color) -> Self { Self(kind: .multiply(color, alphaOnly: false)) }
    public static func alphaMultiply(_ color: Color) -> Self { Self(kind: .multiply(color, alphaOnly: true)) }
}
