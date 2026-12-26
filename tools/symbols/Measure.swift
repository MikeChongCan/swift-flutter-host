// Run on a 3x iOS simulator. Only geometry in pixels leaves the process.
import UIKit

func ink(_ image: UIImage, width: Int, height: Int) -> [Int] {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                            bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.translateBy(x: 0, y: CGFloat(height))
    context.scaleBy(x: 3, y: -3)
    UIGraphicsPushContext(context)
    image.draw(at: .zero)
    UIGraphicsPopContext()
    let bytes = context.data!.assumingMemoryBound(to: UInt8.self)
    var left = width, right = 0, top = height, bottom = 0
    for y in 0..<height {
        for x in 0..<width where bytes[4 * (y * width + x) + 3] > 8 {
            left = min(left, x)
            right = max(right, x + 1)
            top = min(top, y)
            bottom = max(bottom, y + 1)
        }
    }
    precondition(left < right && top < bottom)
    return [left, top, width - right, height - bottom]
}

let weights: [UIImage.SymbolWeight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
let scales: [UIImage.SymbolScale] = [.small, .medium, .large]
func pixels(_ points: CGFloat) -> Int { Int((points * 3).rounded()) }

let rtl = CommandLine.arguments[1] == "--rtl"
let traits = UITraitCollection(layoutDirection: rtl ? .rightToLeft : .leftToRight)
for name in CommandLine.arguments.dropFirst(rtl ? 2 : 1) {
    guard UIImage(systemName: name) != nil else {
        print(name, "missing")
        continue
    }
    for scale in scales {
        for weight in weights {
            autoreleasepool {
                var row = [name]
                for size in 8...60 {
                    let config = UIImage.SymbolConfiguration(pointSize: CGFloat(size), weight: weight, scale: scale)
                    let image = rtl
                        ? UIImage(systemName: name, compatibleWith: traits)!.applyingSymbolConfiguration(config)!
                        : UIImage(systemName: name, withConfiguration: config)!
                    precondition(image.scale == 3)
                    if size == 8 { row.append(image.flipsForRightToLeftLayoutDirection ? "1" : "0") }
                    let w = pixels(image.size.width), h = pixels(image.size.height)
                    let baseline = h - pixels(image.baselineOffsetFromBottom!)
                    let values = [w, h, baseline] + ink(image, width: w, height: h)
                    row.append(contentsOf: values.map(String.init))
                }
                print(row.joined(separator: " "))
            }
        }
    }
    fflush(stdout)
}
