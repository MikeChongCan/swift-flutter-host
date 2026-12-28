#if os(Android)
import Foundation

// swift-corelibs Foundation does not provide Apple's CoreFoundation casts.
public typealias CFData = Data
public typealias CFString = String
public typealias CFDictionary = [String: Any]

extension CGImage {
    /// Creates an image from tight, straight-alpha RGBA rows, top row first.
    public static func _fromRGBA(width: Int, height: Int, data: Data) -> CGImage? {
        guard width > 0, height > 0, width <= Int.max / 4 else { return nil }
        let rowBytes = width * 4
        guard height <= Int.max / rowBytes, data.count == rowBytes * height,
              let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(alphaInfo: .last),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Tight, straight-alpha RGBA rows, top row first.
    public func _rgbaData() -> Data {
        if format.r == 0, format.g == 1, format.b == 2, format.a == 3, format.alpha == .straight,
           bytesPerRow == width * 4, let data = dataProvider?.data, data.count == bytesPerRow * height {
            return data
        }
        return Data(_rgbaBytes())
    }
}
#endif
