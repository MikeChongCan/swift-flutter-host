#if os(Android)
import AndroidMedia
@_exported import CoreGraphics
import Foundation
import _SwiftUICore

public let kCGImagePropertyPixelWidth: CFString = "PixelWidth"
public let kCGImagePropertyPixelHeight: CFString = "PixelHeight"
public let kCGImagePropertyOrientation: CFString = "Orientation"
public let kCGImageSourceCreateThumbnailFromImageAlways: CFString = "CreateThumbnailFromImageAlways"
public let kCGImageSourceCreateThumbnailFromImageIfAbsent: CFString = "CreateThumbnailFromImageIfAbsent"
public let kCGImageSourceCreateThumbnailWithTransform: CFString = "CreateThumbnailWithTransform"
public let kCGImageSourceThumbnailMaxPixelSize: CFString = "ThumbnailMaxPixelSize"
public let kCGImageSourceShouldCache: CFString = "ShouldCache"
public let kCGImageSourceShouldCacheImmediately: CFString = "ShouldCacheImmediately"
public let kCGImageDestinationLossyCompressionQuality: CFString = "LossyCompressionQuality"

/// The first still frame readable by Android. The source keeps compressed data until a decode is requested.
public final class CGImageSource: Sendable {
    static let maxEncodedBytes = 64 * 1024 * 1024
    static let maxDecodePixels = 4 * 1024 * 1024
    static let maxDecodeSide = 8192
    public let _data: Data
    public let _width: Int
    public let _height: Int
    public let _orientation: Int
    public let _type: String

    fileprivate init?(_ data: Data) {
        guard !data.isEmpty, data.count <= Self.maxEncodedBytes else {
            if !data.isEmpty { UnsupportedNotes.shared.add("CGImageSource: encoded image exceeds 64 MiB") }
            return nil
        }
        guard let header = AndroidMedia.call("image.info", data: data), header.count > 12 else {
            if data.dropFirst(4).starts(with: "ftyp".utf8) {
                UnsupportedNotes.shared.add("CGImageSource: Android could not open the HEIF or AVIF image")
            }
            return nil
        }
        let mime = String(decoding: header.dropFirst(12), as: UTF8.self)
        guard let type = Self.types[mime] else {
            UnsupportedNotes.shared.add("CGImageSource: unsupported image format")
            return nil
        }
        _width = Self.dimension(header, offset: 0)
        _height = Self.dimension(header, offset: 4)
        _orientation = Self.dimension(header, offset: 8)
        guard _width > 0, _height > 0, (1...8).contains(_orientation) else { return nil }
        _type = type
        _data = data
    }

    private static let types = [
        "image/jpeg": "public.jpeg", "image/png": "public.png", "image/gif": "com.compuserve.gif",
        "image/webp": "org.webmproject.webp", "image/heif": "public.heic", "image/heic": "public.heic",
        "image/avif": "public.avif", "image/bmp": "com.microsoft.bmp",
    ]

    public var _requiresSampling: Bool {
        _width > Self.maxDecodeSide || _height > Self.maxDecodeSide || _width * _height > Self.maxDecodePixels
    }

    /// Decodes into a bounded bitmap. Limits refer to the output axes after any orientation transform.
    public func _decode(transform: Bool, maxWidth: Int? = nil, maxHeight: Int? = nil) -> CGImage? {
        guard let result = AndroidMedia.call("image.decode", request(transform: transform, maxWidth: maxWidth, maxHeight: maxHeight), data: _data),
              result.count > 8 else {
            UnsupportedNotes.shared.add("CGImageSource: Android could not decode the image")
            return nil
        }
        return CGImage._fromRGBA(width: Self.dimension(result, offset: 0), height: Self.dimension(result, offset: 4), data: result.dropFirst(8))
    }

    public func _transcode(to type: String, quality: Double = 1, maxWidth: Int? = nil, maxHeight: Int? = nil) -> Data? {
        guard let fields = format(type, quality: quality) else { return nil }
        var options = request(transform: true, maxWidth: maxWidth, maxHeight: maxHeight)
        options.merge(fields) { _, new in new }
        guard let result = AndroidMedia.call("image.transcode", options, data: _data) else {
            UnsupportedNotes.shared.add("ImageIO: Android could not transcode the image")
            return nil
        }
        return result
    }

    private func request(transform: Bool, maxWidth: Int?, maxHeight: Int?) -> [String: Any] {
        var options: [String: Any] = ["transform": transform, "orientation": _orientation, "thumbnail": maxWidth != nil || maxHeight != nil]
        options["maxWidth"] = maxWidth.map { min($0, Self.maxDecodeSide) }
        options["maxHeight"] = maxHeight.map { min($0, Self.maxDecodeSide) }
        return options
    }

    private static func dimension(_ data: Data, offset: Int) -> Int {
        data.withUnsafeBytes { Int(UInt32(bigEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self))) }
    }
}

public func CGImageSourceCreateWithData(_ data: CFData, _ options: CFDictionary?) -> CGImageSource? {
    CGImageSource(data)
}

public func CGImageSourceGetType(_ source: CGImageSource) -> CFString? { source._type }

public func CGImageSourceGetCount(_ source: CGImageSource) -> Int {
    if source._type == "com.compuserve.gif" || source._type == "org.webmproject.webp" {
        UnsupportedNotes.shared.add("CGImageSourceGetCount: only the first GIF or WebP frame is supported")
    }
    return 1
}

public func CGImageSourceCopyPropertiesAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CFDictionary? {
    guard index == 0 else { return nil }
    return [kCGImagePropertyPixelWidth: NSNumber(value: source._width),
            kCGImagePropertyPixelHeight: NSNumber(value: source._height),
            kCGImagePropertyOrientation: NSNumber(value: source._orientation)]
}

public func CGImageSourceCreateImageAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    guard index == 0 else { return nil }
    if source._requiresSampling {
        UnsupportedNotes.shared.add("CGImageSourceCreateImageAtIndex: downsampled to the bitmap memory limit")
    }
    return source._decode(transform: false)
}

public func CGImageSourceCreateThumbnailAtIndex(_ source: CGImageSource, _ index: Int, _ options: CFDictionary?) -> CGImage? {
    guard index == 0 else { return nil }
    // Android's codec decodes from the primary image. Embedded preview extraction is unavailable.
    guard options?[kCGImageSourceCreateThumbnailFromImageAlways] as? Bool == true ||
          options?[kCGImageSourceCreateThumbnailFromImageIfAbsent] as? Bool == true else {
        UnsupportedNotes.shared.add("CGImageSourceCreateThumbnailAtIndex: embedded thumbnails are unavailable")
        return nil
    }
    let maxSize = (options?[kCGImageSourceThumbnailMaxPixelSize] as? NSNumber)?.intValue ?? CGImageSource.maxDecodeSide
    guard maxSize > 0 else { return nil }
    if maxSize > CGImageSource.maxDecodeSide || maxSize > 2048 && source._requiresSampling {
        UnsupportedNotes.shared.add("CGImageSourceCreateThumbnailAtIndex: bitmap memory limit applies")
    }
    return source._decode(transform: options?[kCGImageSourceCreateThumbnailWithTransform] as? Bool == true,
                          maxWidth: maxSize, maxHeight: maxSize)
}

/// A JPEG or PNG written to mutable data when finalized. Only still images are supported.
public final class CGImageDestination {
    fileprivate let output: NSMutableData
    fileprivate let type: String
    fileprivate var image: CGImage?
    fileprivate var quality: Double = 1
    fileprivate var invalid = false
    fileprivate var finalized = false

    fileprivate init(output: NSMutableData, type: String) { (self.output, self.type) = (output, type) }
}

public func CGImageDestinationCreateWithData(_ data: NSMutableData, _ type: CFString, _ count: Int, _ options: CFDictionary?) -> CGImageDestination? {
    guard count == 1, supportedOutput(type) else {
        UnsupportedNotes.shared.add("CGImageDestinationCreateWithData: only a single JPEG or PNG image is supported")
        return nil
    }
    return CGImageDestination(output: data, type: type)
}

public func CGImageDestinationAddImage(_ destination: CGImageDestination, _ image: CGImage, _ properties: CFDictionary?) {
    guard !destination.finalized else { return }
    guard destination.image == nil else { destination.invalid = true; return }
    if let properties, properties.keys.contains(where: { $0 != kCGImageDestinationLossyCompressionQuality }) {
        UnsupportedNotes.shared.add("CGImageDestinationAddImage: only compression quality is supported")
    }
    destination.quality = (properties?[kCGImageDestinationLossyCompressionQuality] as? NSNumber)?.doubleValue ?? 1
    destination.image = image
}

public func CGImageDestinationFinalize(_ destination: CGImageDestination) -> Bool {
    guard !destination.finalized else { return false }
    destination.finalized = true
    guard !destination.invalid, let image = destination.image,
          let data = _encodeImage(image, as: destination.type, quality: destination.quality) else { return false }
    destination.output.append(data)
    return true
}

public func _encodeImage(_ image: CGImage, as type: String, quality: Double = 1) -> Data? {
    guard var fields = format(type, quality: quality) else { return nil }
    guard image.width <= CGImageSource.maxDecodeSide, image.height <= CGImageSource.maxDecodeSide,
          image.width * image.height <= CGImageSource.maxDecodePixels else {
        UnsupportedNotes.shared.add("CGImageDestination: image exceeds the bitmap memory limit")
        return nil
    }
    fields["width"] = image.width
    fields["height"] = image.height
    return AndroidMedia.call("image.encode", fields, data: image._rgbaData())
}

/// Transcodes a picker file without passing the encoded source or decoded bitmap through JNI.
public func _makeCompatibleJPEG(from input: URL, to output: URL) -> Bool {
    AndroidMedia.call("image.compatibleFile", ["input": input.path, "output": output.path, "transform": true]) == Data([1])
}

private func supportedOutput(_ type: String) -> Bool { type == "public.jpeg" || type == "public.png" }

private func format(_ type: String, quality: Double) -> [String: Any]? {
    guard supportedOutput(type), quality.isFinite else { return nil }
    return ["format": type, "quality": Int((min(1, max(0, quality)) * 100).rounded())]
}
#endif
