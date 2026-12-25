import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

/// A glyph of the font Material Symbols (Apache 2.0), addressed by its ligature. SF Symbols may only be used on Apple platforms.
public struct SymbolGlyph: Hashable, Sendable {
    public var text: String
    /// Drawn with the font's FILL axis at 1.
    public var filled: Bool

    public init(text: String, filled: Bool) {
        self.text = text
        self.filled = filled
    }

    /// The glyph for an SF Symbol. `isExact` is false if there is none for the whole name and the one of a shorter name stands in:
    /// `person.crop.circle.badge.plus` → `person.crop.circle`. Nil: not even that.
    public static func find(_ name: String) -> (glyph: SymbolGlyph, isExact: Bool)? {
        let fill = ".fill"
        if let direct = SymbolNames.table[name] { return (direct, true) }
        if name.hasSuffix(fill), let glyph = SymbolNames.table[String(name.dropLast(fill.count))] {
            return (SymbolGlyph(text: glyph.text, filled: true), true)
        }
        var candidate = name, filled = false
        while let dot = candidate.lastIndex(of: ".") {
            if candidate[dot...] == fill { filled = true }
            candidate = String(candidate[..<dot])
            if let glyph = SymbolNames.table[candidate] { return (SymbolGlyph(text: glyph.text, filled: glyph.filled || filled), false) }
            if let glyph = SymbolNames.table[candidate + fill] { return (SymbolGlyph(text: glyph.text, filled: true), false) }
        }
        return nil
    }
}

extension ResolvedImage {
    /// The font size for a symbol's glyph. Material glyphs fill their em square; SF Symbols of the same point size are about 1.2 times
    /// taller than the font's cap height.
    public var symbolSize: CGFloat {
        let factor: CGFloat = switch scale {
        case .small: 0.8
        case .medium: 1
        case .large: 1.3
        }
        return pointSize * factor * 1.2
    }
}
