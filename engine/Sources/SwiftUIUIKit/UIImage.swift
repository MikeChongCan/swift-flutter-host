import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if os(Android) || canImport(Darwin)
import ImageIO
#endif
import _SwiftUICore

/// An image file, a bitmap, or a symbol. Encoded photos are held without reading their pixels.
open class UIImage: NSObject, _ShareImage, @unchecked Sendable {
    private enum Source {
        case file(_EncodedImage), bitmap(CGImage, prepared: _EncodedImage?), symbol(String), nothing
        #if os(Android)
        case picture(CGImageSource)
        #endif
    }

    public var _shareImage: _EncodedImage? {
        switch source {
        case .file(let file): return file
        case .bitmap(let image, let prepared): return prepared ?? Self.encoded(image, scale: scale)
        #if os(Android)
        case .picture(let picture):
            return _EncodedImage(data: picture._data, scale: scale) ?? displayFile
        #endif
        default: return nil
        }
    }

    private let source: Source
    /// In points, after applying the orientation.
    public let size: CGSize
    public let scale: CGFloat
    public enum Orientation: Int, Sendable { case up, down, left, right, upMirrored, downMirrored, leftMirrored, rightMirrored }
    public var imageOrientation: Orientation {
        let orientation: Int
        switch source {
        case .file(let file): orientation = file.exifOrientation
        #if os(Android)
        case .picture(let picture): orientation = picture._orientation
        #endif
        default: return .up
        }
        switch orientation {
        case 2: return .upMirrored
        case 3: return .down
        case 4: return .downMirrored
        case 5: return .leftMirrored
        case 6: return .right
        case 7: return .rightMirrored
        case 8: return .left
        default: return .up
        }
    }

    /// Main actor only.
    private var shown: Image?

    private init(source: Source, size: CGSize, scale: CGFloat) { (self.source, self.size, self.scale) = (source, size, scale) }

    public convenience init?(data: Data) { self.init(data: data, scale: 1) }

    public convenience init?(data: Data, scale: CGFloat) {
        guard scale > 0, scale.isFinite else { return nil }
        #if os(Android)
        guard let picture = CGImageSourceCreateWithData(data, nil) else { return nil }
        let swapped = picture._orientation >= 5
        let width = CGFloat(swapped ? picture._height : picture._width) / scale
        let height = CGFloat(swapped ? picture._width : picture._height) / scale
        guard width.isFinite, height.isFinite else { return nil }
        self.init(source: .picture(picture), size: CGSize(width: width, height: height), scale: scale)
        #else
        guard let file = _EncodedImage(data: data, scale: scale) else {
            if data.dropFirst(4).starts(with: Data("ftyp".utf8)) { note("UIImage(data:) with HEIC") }
            return nil
        }
        self.init(source: .file(file), size: file.size, scale: scale)
        #endif
    }

    public convenience init(cgImage: CGImage) { self.init(bitmap: cgImage, scale: 1) }

    fileprivate convenience init(bitmap: CGImage, scale: CGFloat, prepared: _EncodedImage? = nil) {
        self.init(source: .bitmap(bitmap, prepared: prepared),
                  size: CGSize(width: CGFloat(bitmap.width) / scale, height: CGFloat(bitmap.height) / scale), scale: scale)
    }

    fileprivate convenience init(emptySize: CGSize, scale: CGFloat) { self.init(source: .nothing, size: emptySize, scale: scale) }

    /// Its `size` is zero: only the view that shows it knows the font.
    public convenience init?(systemName name: String) { self.init(source: .symbol(name), size: .zero, scale: 1) }

    open func jpegData(compressionQuality: CGFloat) -> Data? {
        #if os(Android)
        if case .picture(let picture) = source { return picture._transcode(to: "public.jpeg", quality: Double(compressionQuality)) }
        if let image = cgImage { return _encodeImage(image, as: "public.jpeg", quality: Double(compressionQuality)) }
        #elseif canImport(Darwin)
        if let image = cgImage { return Self.encodedData(image, type: "public.jpeg", quality: compressionQuality) }
        #endif
        note("UIImage.jpegData")
        return nil
    }

    open var cgImage: CGImage? {
        switch source {
        case .bitmap(let image, _): return image
        #if os(Android)
        case .picture(let picture): return CGImageSourceCreateImageAtIndex(picture, 0, nil)
        #elseif canImport(Darwin)
        case .file(let file):
            guard let image = CGImageSourceCreateWithData(file.data as CFData, nil) else { return nil }
            return CGImageSourceCreateImageAtIndex(image, 0, nil)
        #endif
        default:
            note("UIImage.cgImage")
            return nil
        }
    }

    open func byPreparingForDisplay() async -> UIImage? {
        await Task.detached { self.prepared(maxWidth: nil, maxHeight: nil) }.value
    }

    open func byPreparingThumbnail(ofSize size: CGSize) async -> UIImage? {
        guard let width = Self.pixelCount(size.width * scale), let height = Self.pixelCount(size.height * scale) else { return nil }
        return await Task.detached { self.prepared(maxWidth: width, maxHeight: height) }.value
    }

    private func prepared(maxWidth: Int?, maxHeight: Int?) -> UIImage? {
        #if os(Android)
        if case .picture(let picture) = source {
            return picture._decode(transform: true, maxWidth: maxWidth, maxHeight: maxHeight).map(preparedBitmap)
        }
        #endif
        guard let image = cgImage else { return nil }
        guard let maxWidth, let maxHeight else { return preparedBitmap(image) }
        let ratio = min(1, CGFloat(maxWidth) / CGFloat(image.width), CGFloat(maxHeight) / CGFloat(image.height))
        if ratio == 1 { return preparedBitmap(image) }
        let width = max(1, Int(CGFloat(image.width) * ratio)), height = max(1, Int(CGFloat(image.height) * ratio))
        guard let context = Self.bitmapContext(width: width, height: height) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage().map(preparedBitmap)
    }

    private func preparedBitmap(_ image: CGImage) -> UIImage {
        if case .bitmap(let bitmap, let prepared) = source, prepared != nil, bitmap === image { return self }
        return UIImage(bitmap: image, scale: scale, prepared: Self.encoded(image, scale: scale))
    }

    open func draw(in rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { note("UIImage.draw outside a renderer"); return }
        guard rect.width > 0, rect.height > 0 else { return }
        let pixels: CGImage?
        #if os(Android)
        if case .picture(let picture) = source {
            let matrix = context.ctm
            let width = Self.pixelCount(rect.width * hypot(matrix.a, matrix.b))
            let height = Self.pixelCount(rect.height * hypot(matrix.c, matrix.d))
            pixels = picture._decode(transform: true, maxWidth: width, maxHeight: height)
        } else { pixels = cgImage }
        #else
        pixels = cgImage
        #endif
        guard let pixels else { return }
        // The renderer is top-down. CGContext inserts the bitmap with its top at the rect's greater y.
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: 1, y: -1)
        context.draw(pixels, in: CGRect(origin: .zero, size: rect.size))
    }

    private var displayFile: _EncodedImage? {
        switch source {
        case .file(let file): return file
        case .bitmap(let image, let prepared): return prepared ?? Self.encoded(image, scale: scale)
        #if os(Android)
        case .picture(let picture):
            if !picture._requiresSampling, picture._orientation == 1, let file = _EncodedImage(data: picture._data, scale: scale) {
                return file
            }
            let type = picture._type == "public.jpeg" || picture._type == "public.heic" ? "public.jpeg" : "public.png"
            guard let data = picture._transcode(to: type, quality: 0.93) else { return nil }
            return _EncodedImage(data: data, scale: scale)
        #endif
        default: return nil
        }
    }

    private static func encoded(_ image: CGImage, scale: CGFloat) -> _EncodedImage? {
        #if os(Android)
        let data = _encodeImage(image, as: "public.png")
        #elseif canImport(Darwin)
        let data = encodedData(image, type: "public.png", quality: 1)
        #else
        let data: Data? = image._pngData()
        #endif
        return data.flatMap { _EncodedImage(data: $0, scale: scale) }
    }

    #if canImport(Darwin)
    private static func encodedData(_ image: CGImage, type: String, quality: CGFloat) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return data as Data
    }
    #endif

    fileprivate static func pixelCount(_ count: CGFloat) -> Int? {
        guard count > 0, count.isFinite else { return nil }
        return Int(min(8192, count.rounded(.up)))
    }

    fileprivate static func bitmapContext(width: Int, height: Int, opaque: Bool = false) -> CGContext? {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)
    }

    @MainActor
    var image: Image {
        if let shown { return shown }
        let result: Image
        if case .symbol(let name) = source {
            result = Image(systemName: name)
        } else if let file = displayFile {
            let decoded = ViewGraph._live.last?._backend?.decodeImage(file.data, scale: scale)
            result = Image(_platformImage: PlatformImage(object: decoded?.object ?? file, size: size))
        } else {
            result = Image(_platformImage: PlatformImage(object: self, size: size))
        }
        shown = result
        return result
    }
}

extension Image {
    @MainActor
    public init(uiImage: UIImage) { self = uiImage.image }
}

public class UIGraphicsImageRendererFormat: NSObject {
    /// The pixels of a point.
    public var scale: CGFloat = 1
    public var opaque = false
    public required override init() {}
    public convenience init(for traitCollection: UITraitCollection) {
        self.init()
        if traitCollection.displayScale > 0 { scale = traitCollection.displayScale }
    }
    public static func `default`() -> Self { self.init() }
}

public final class UIGraphicsImageRendererContext: NSObject {
    public let cgContext: CGContext
    fileprivate init(_ context: CGContext) { cgContext = context }
    public func fill(_ rect: CGRect) { cgContext.fill(rect) }
}

private let graphicsContextKey = "SwiftUIUIKit.UIGraphicsImageRenderer"

public func UIGraphicsGetCurrentContext() -> CGContext? {
    (Thread.current.threadDictionary[graphicsContextKey] as? UIGraphicsImageRendererContext)?.cgContext
}

public class UIGraphicsImageRenderer: NSObject {
    private let bounds: CGRect
    private let scale: CGFloat
    private let opaque: Bool

    public init(bounds: CGRect, format: UIGraphicsImageRendererFormat = .default()) {
        self.bounds = bounds
        scale = format.scale
        opaque = format.opaque
    }

    public convenience init(size: CGSize, format: UIGraphicsImageRendererFormat = .default()) {
        self.init(bounds: CGRect(origin: .zero, size: size), format: format)
    }

    public func image(actions: (UIGraphicsImageRendererContext) -> Void) -> UIImage {
        let w = bounds.width * scale, h = bounds.height * scale
        guard w <= 8192, h <= 8192, let width = UIImage.pixelCount(w), let height = UIImage.pixelCount(h),
              width * height <= 4 * 1024 * 1024,
              let context = UIImage.bitmapContext(width: width, height: height, opaque: opaque) else {
            note("UIGraphicsImageRenderer: invalid size or bitmap memory limit exceeded")
            return UIImage(emptySize: bounds.size, scale: scale)
        }
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -bounds.minX, y: -bounds.minY)
        let rendererContext = UIGraphicsImageRendererContext(context)
        let previous = Thread.current.threadDictionary[graphicsContextKey]
        Thread.current.threadDictionary[graphicsContextKey] = rendererContext
        defer { Thread.current.threadDictionary[graphicsContextKey] = previous }
        actions(rendererContext)
        return context.makeImage().map { UIImage(bitmap: $0, scale: scale) } ?? UIImage(emptySize: bounds.size, scale: scale)
    }
}
