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

    static func contains(_ name: String) -> Bool {
        sf_symbol_metrics(name, 0, false, 17, nil) >= 0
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
            sf_symbol_metrics(name, variant, image.layoutDirection == .rightToLeft,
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
