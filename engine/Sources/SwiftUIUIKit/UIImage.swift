import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import _SwiftUICore

/// An image file (PNG, JPEG, GIF, WebP) or a symbol. Its size comes from the file; its pixels are only there where the backend can decode them.
open class UIImage: NSObject, _ShareImage, @unchecked Sendable {
    private enum Source {
        case file(_EncodedImage), symbol(String)
        /// Asked for from something that cannot draw here.
        case nothing
    }

    public var _shareImage: _EncodedImage? {
        if case .file(let file) = source { return file }
        return nil
    }

    private let source: Source
    /// In points.
    public let size: CGSize
    public let scale: CGFloat
    public enum Orientation: Int, Sendable { case up, down, left, right, upMirrored, downMirrored, leftMirrored, rightMirrored }
    public var imageOrientation: Orientation {
        switch _shareImage?.exifOrientation {
        case 2: .upMirrored
        case 3: .down
        case 4: .downMirrored
        case 5: .leftMirrored
        case 6: .right
        case 7: .rightMirrored
        case 8: .left
        default: .up
        }
    }
    /// Main actor only.
    private var shown: Image?

    private init(source: Source, size: CGSize, scale: CGFloat) { (self.source, self.size, self.scale) = (source, size, scale) }

    /// Nil if it is no image, or of a kind that is not known here (HEIC).
    public convenience init?(data: Data) {
        self.init(data: data, scale: 1)
    }

    public convenience init?(data: Data, scale: CGFloat) {
        guard let file = _EncodedImage(data: data, scale: scale) else {
            if data.dropFirst(4).starts(with: Data("ftyp".utf8)) { note("UIImage(data:) with HEIC") }
            return nil
        }
        self.init(source: .file(file), size: file.size, scale: scale)
    }

    /// Its `size` is zero: only the view that shows it knows the font.
    public convenience init?(systemName name: String) { self.init(source: .symbol(name), size: .zero, scale: 1) }

    static func blank(size: CGSize, scale: CGFloat) -> UIImage { UIImage(source: .nothing, size: size, scale: scale) }

    /// Always nil here, and reported: there is no encoder.
    open func jpegData(compressionQuality: CGFloat) -> Data? {
        note("UIImage.jpegData")
        return nil
    }

    /// Always nil here, and reported.
    open var cgImage: CGImage? {
        note("UIImage.cgImage")
        return nil
    }

    /// Draws nothing here, and is reported.
    open func draw(in rect: CGRect) { note("UIImage.draw") }

    /// Decoded once by the backend. If it cannot, the backend gets this object with its size and reports it.
    @MainActor
    var image: Image {
        if let shown { return shown }
        var result = Image(_platformImage: PlatformImage(object: self, size: size))
        switch source {
        case .symbol(let name): result = Image(systemName: name)
        case .file(let file):
            // An image made before the window opens must still carry its bytes to the first draw.
            guard let backend = ViewGraph._live.last?._backend else {
                return Image(_platformImage: PlatformImage(object: file, size: size))
            }
            if let decoded = backend.decodeImage(file.data, scale: scale) { result = Image(_platformImage: decoded) }
        case .nothing: break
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
    public required override init() {}
    public static func `default`() -> Self { self.init() }
}

public final class UIGraphicsImageRendererContext: NSObject {}

/// Cannot draw here: the image has the size that was asked for and no content, and the use is reported.
public class UIGraphicsImageRenderer: NSObject {
    private let size: CGSize, scale: CGFloat

    public init(size: CGSize, format: UIGraphicsImageRendererFormat = .default()) { (self.size, scale) = (size, format.scale) }
    public convenience init(bounds: CGRect, format: UIGraphicsImageRendererFormat = .default()) { self.init(size: bounds.size, format: format) }

    public func image(actions: (UIGraphicsImageRendererContext) -> Void) -> UIImage {
        note("UIGraphicsImageRenderer")
        actions(UIGraphicsImageRendererContext())
        return .blank(size: size, scale: scale)
    }
}
