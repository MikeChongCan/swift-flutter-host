#if os(Android)
import Foundation

extension CGImage {
    /// One byte per pixel, composited over white. Sample large rendered pages before crossing JNI.
    public func _textRaster() -> (width: Int, height: Int, data: Data) {
        let scale = min(1, 8192 / Double(max(width, height)), sqrt(4194304 / (Double(width) * Double(height))))
        let w = max(1, Int(Double(width) * scale)), h = max(1, Int(Double(height) * scale))
        if format.bytesPerPixel == 1, format.a < 0, bytesPerRow == w, w == width, h == height,
           let data = dataProvider?.data, data.count == w * h { return (w, h, data) }
        var raster = Data(count: w * h)
        raster.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            bytes.withUnsafeBufferPointer { input in
                for y in 0..<h {
                    let row = input.baseAddress! + ((2 * y + 1) * height / (2 * h)) * bytesPerRow
                    for x in 0..<w {
                        let p = row + ((2 * x + 1) * width / (2 * w)) * format.bytesPerPixel
                        let a = format.a < 0 ? 255 : Int(p[format.a])
                        var value = format.alphaOnly ? 0 : (77 * Int(p[format.r]) + 150 * Int(p[format.g]) + 29 * Int(p[format.b])) >> 8
                        if format.alpha == .straight { value = value * a / 255 }
                        out[y * w + x] = UInt8(clamping: value + 255 - a)
                    }
                }
            }
        }
        return (w, h, raster)
    }
}
#endif
