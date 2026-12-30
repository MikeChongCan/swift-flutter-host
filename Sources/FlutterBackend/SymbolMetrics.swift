import CHost
import Foundation
import _SwiftUICore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// UIKit rounds the edges separately. A single advance or height in ems
/// cannot reproduce the pixel steps, even at a fixed weight and scale.
struct SymbolMetrics {
    let box: CGSize
    let baseline: CGFloat
    let ink: CGRect
    let mirror: Bool

    /// Some actions have a dedicated Material glyph but no entry in the UIKit
    /// sweep. Use the same glyph's measured counterpart or its symbol family
    /// for layout only. Regenerating the table can supersede any of these.
    private static func lookup(_ name: String, _ variant: Int32, _ rtl: Bool, _ size: Double,
                               _ output: UnsafeMutablePointer<Double>?) -> Int32 {
        let exact = sf_symbol_metrics(name, variant, rtl, size, output)
        guard exact < 0 else { return exact }
        let filled = name.hasSuffix(".fill")
        let base = filled ? String(name.dropLast(5)) : name
        let reference: String
        switch base {
        case "person.crop.circle.badge.minus": reference = "person.badge.minus"
        case "pencil.tip.crop.circle": reference = "hand.draw"
        case "rectangle.stack.badge.plus": reference = "plus.rectangle.on.rectangle"
        case "rectangle.stack.badge.minus": reference = "rectangle.stack"
        case "calendar.badge.clock": reference = "calendar.badge.plus"
        case "link.badge.plus": reference = "link"
        case "person.2.badge.key": reference = "person.badge.key"
        case "person.2.slash": reference = "person.2"
        case "star.slash": reference = "star"
        case "sun.max.trianglebadge.exclamationmark": reference = "sun.max"
        default: return -1
        }
        if filled {
            let result = sf_symbol_metrics(reference + ".fill", variant, rtl, size, output)
            if result >= 0 { return result }
        }
        return sf_symbol_metrics(reference, variant, rtl, size, output)
    }

    static func contains(_ name: String) -> Bool {
        lookup(name, 0, false, 17, nil) >= 0
    }

    init?(image: ResolvedImage) {
        guard case .system(let name) = image.source, image.pointSize.isFinite else { return nil }
        let scale: Int32 = switch image.scale {
        case .small: 0
        case .medium: 1
        case .large: 2
        }
        let variant = scale * 9 + Int32(image.weight.cssValue) / 100 - 1
        var values = (0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
        let result = withUnsafeMutableBytes(of: &values) { bytes in
            Self.lookup(name, variant, image.layoutDirection == .rightToLeft,
                        Double(image.pointSize), bytes.bindMemory(to: Double.self).baseAddress)
        }
        guard result >= 0 else { return nil }
        mirror = result == 1
        let ink = CGRect(x: values.3, y: values.4, width: values.5 - values.3, height: values.6 - values.4)
        if image.isResizable {
            // iOS drops the margins of a resizable symbol: its own size is that of the ink, and the ink fills any frame.
            box = ink.size
            baseline = ink.height
            self.ink = CGRect(origin: .zero, size: ink.size)
        } else {
            box = CGSize(width: values.0, height: values.1)
            baseline = CGFloat(values.2)
            self.ink = ink
        }
    }
}

extension ResolvedImage {
    var symbolMetrics: SymbolMetrics? { SymbolMetrics(image: self) }
}
