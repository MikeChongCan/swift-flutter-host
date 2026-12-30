import Foundation

/// A single immutable image file. A backend can keep the encoded bytes until it needs the pixels.
public final class _EncodedImage: Sendable {
    public var exifOrientation: Int { ImageHeader.orientation(of: data) }
    public let data: Data
    public let scale: CGFloat
    public let size: CGSize

    public init?(data: Data, scale: CGFloat = 1) {
        guard scale > 0, scale.isFinite, let pixels = ImageHeader.size(of: data) else { return nil }
        self.data = data
        self.scale = scale
        size = CGSize(width: pixels.width / scale, height: pixels.height / scale)
        guard size.width.isFinite, size.height.isFinite else { return nil }
    }
}

/// What the first bytes of an image file say: is it one, and how large. No pixel is decoded.
enum ImageHeader {
    /// In pixels, upright: a photo that a camera saved lying down has its sides swapped.
    static func size(of data: Data) -> CGSize? {
        let bytes = Bytes(data: data)
        let size = png(bytes) ?? jpeg(bytes)?.size ?? gif(bytes) ?? webp(bytes)
        guard let size, size.width > 0, size.height > 0 else { return nil }
        return CGSize(width: size.width, height: size.height)
    }

    private typealias Size = (width: Int, height: Int)

    private struct Bytes {
        let data: Data
        /// Nil behind the end: the file is cut off.
        subscript(_ place: Int) -> Int? {
            place >= 0 && place < data.count ? Int(data[data.startIndex + place]) : nil
        }
        func number(_ place: Int, _ count: Int, littleEndian: Bool = false) -> Int? {
            var value = 0
            for i in 0..<count {
                guard let byte = self[place + (littleEndian ? count - 1 - i : i)] else { return nil }
                value = value << 8 | byte
            }
            return value
        }
        func has(_ text: String, at place: Int) -> Bool {
            text.utf8.enumerated().allSatisfy { self[place + $0.offset] == Int($0.element) }
        }
    }

    private static func png(_ bytes: Bytes) -> Size? {
        guard bytes[0] == 0x89, bytes.has("PNG", at: 1), bytes.has("IHDR", at: 12),
              let width = bytes.number(16, 4), let height = bytes.number(20, 4) else { return nil }
        return (width, height)
    }

    private static func gif(_ bytes: Bytes) -> Size? {
        guard bytes.has("GIF8", at: 0), let width = bytes.number(6, 2, littleEndian: true), let height = bytes.number(8, 2, littleEndian: true) else { return nil }
        return (width, height)
    }

    private static func webp(_ bytes: Bytes) -> Size? {
        guard bytes.has("RIFF", at: 0), bytes.has("WEBP", at: 8) else { return nil }
        if bytes.has("VP8X", at: 12), let width = bytes.number(24, 3, littleEndian: true), let height = bytes.number(27, 3, littleEndian: true) {
            return (width + 1, height + 1)
        }
        if bytes.has("VP8L", at: 12), let both = bytes.number(21, 4, littleEndian: true) { return (both & 0x3FFF + 1, both >> 14 & 0x3FFF + 1) }
        if bytes.has("VP8 ", at: 12), let width = bytes.number(26, 2, littleEndian: true), let height = bytes.number(28, 2, littleEndian: true) {
            return (width & 0x3FFF, height & 0x3FFF)
        }
        return nil
    }

    static func orientation(of data: Data) -> Int {
        jpeg(Bytes(data: data))?.orientation ?? 1
    }

    private static func jpeg(_ bytes: Bytes) -> (size: Size, orientation: Int)? {
        guard bytes.number(0, 2) == 0xFFD8 else { return nil }
        var place = 2, orientation = 1
        while bytes[place] == 0xFF, let marker = bytes[place + 1] {
            // Fill bytes before a marker.
            if marker == 0xFF { place += 1; continue }
            guard let length = bytes.number(place + 2, 2), length >= 2 else { return nil }
            switch marker {
            case 0xE1 where bytes.has("Exif", at: place + 4): orientation = readOrientation(bytes, tiff: place + 10, end: place + 2 + length)
            case 0xC0...0xCF where ![0xC4, 0xC8, 0xCC].contains(marker):
                guard let height = bytes.number(place + 5, 2), let width = bytes.number(place + 7, 2) else { return nil }
                return ((5...8).contains(orientation) ? (height, width) : (width, height), orientation)
            // The pixels begin, or the file ends, without a size.
            case 0xDA, 0xD9: return nil
            default: break
            }
            place += 2 + length
        }
        return nil
    }

    /// The orientations 5 to 8 of EXIF are turned by a quarter.
    private static func readOrientation(_ bytes: Bytes, tiff: Int, end: Int) -> Int {
        let little = bytes.has("II", at: tiff)
        guard little || bytes.has("MM", at: tiff), let first = bytes.number(tiff + 4, 4, littleEndian: little),
              let count = bytes.number(tiff + first, 2, littleEndian: little) else { return 1 }
        for i in 0..<count {
            let entry = tiff + first + 2 + 12 * i
            guard entry + 12 <= end else { return 1 }
            if bytes.number(entry, 2, littleEndian: little) == 0x0112 { return bytes.number(entry + 8, 2, littleEndian: little) ?? 1 }
        }
        return 1
    }
}
