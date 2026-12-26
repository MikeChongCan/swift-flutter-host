// Some system images substitute a different resource in RTL even when
// flipsForRightToLeftLayoutDirection is false. Compare the two in memory.
import UIKit

func raster(_ name: String, _ direction: UITraitEnvironmentLayoutDirection) -> [UInt8]? {
    let traits = UITraitCollection(layoutDirection: direction)
    var pixels: [UInt8]?
    traits.performAsCurrent {
        guard let image = UIImage(systemName: name, compatibleWith: traits)?
            .applyingSymbolConfiguration(.init(pointSize: 40)) else { return }
        let w = Int((image.size.width * 3).rounded()), h = Int((image.size.height * 3).rounded())
        let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.translateBy(x: direction == .rightToLeft ? CGFloat(w) : 0, y: CGFloat(h))
        context.scaleBy(x: direction == .rightToLeft ? -3 : 3, y: -3)
        UIGraphicsPushContext(context)
        image.draw(at: .zero)
        UIGraphicsPopContext()
        let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
        pixels = (0..<(w * h)).map { bytes[4 * $0 + 3] }
        if direction == .rightToLeft {
            // Second half is the unreflected RTL sample.
            for y in 0..<h {
                for x in 0..<w { pixels!.append(bytes[4 * (y * w + w - 1 - x) + 3]) }
            }
        }
    }
    return pixels
}

for name in CommandLine.arguments.dropFirst() {
    autoreleasepool {
        guard let left = raster(name, .leftToRight), let right = raster(name, .rightToLeft) else { return }
        guard right.count == 2 * left.count else { print(name, "different"); return }
        var reflected = 0, unchanged = 0
        for i in left.indices {
            reflected += abs(Int(left[i]) - Int(right[i]))
            unchanged += abs(Int(left[i]) - Int(right[i + left.count]))
        }
        if reflected < unchanged { print(name, reflected, unchanged) }
    }
}
