import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Repeats a region of an image as a shape style.
public struct ImagePaint: ShapeStyle, Sendable {
    public var image: Image
    public var sourceRect: CGRect
    public var scale: CGFloat

    public init(image: Image, sourceRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), scale: CGFloat = 1) {
        self.image = image
        self.sourceRect = sourceRect
        self.scale = scale
    }

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        func unavailable(_ reason: String) -> ResolvedPaint {
            UnsupportedNotes.shared.add("ImagePaint: \(reason)")
            return .color(Color.clear.resolve(in: environment))
        }
        let rect = sourceRect
        guard [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height, scale].allSatisfy({ Float($0).isFinite }),
              rect.origin.x >= 0, rect.origin.y >= 0, Float(rect.size.width) > 0, Float(rect.size.height) > 0,
              rect.maxX <= 1, rect.maxY <= 1, Float(scale) > 0 else {
            return unavailable("sourceRect must be a nonempty unit-space rectangle and scale must be positive and finite")
        }
        if case .system = image.source { return unavailable("symbol images cannot be used as bitmap patterns") }
        if environment._isRedacted { return unavailable("redacted images cannot be used as patterns") }
        if image.isTemplate { UnsupportedNotes.shared.add("ImagePaint: template rendering is unavailable; using the bitmap colors") }
        if image.capInsets != EdgeInsets() { UnsupportedNotes.shared.add("ImagePaint: image cap insets are unavailable in patterns") }
        return .image(ResolvedImagePaint(source: image.source, sourceRect: rect, scale: scale, opacity: 1))
    }
}

extension ShapeStyle where Self == ImagePaint {
    public static func image(_ image: Image, sourceRect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1), scale: CGFloat = 1) -> ImagePaint {
        ImagePaint(image: image, sourceRect: sourceRect, scale: scale)
    }
}

public struct ResolvedImagePaint: Hashable, Sendable {
    public let source: ResolvedImage.Source
    public let sourceRect: CGRect
    public let scale: CGFloat
    public var opacity: Double

    public func hash(into hasher: inout Hasher) {
        hasher.combine(source)
        for value in [sourceRect.origin.x, sourceRect.origin.y, sourceRect.size.width, sourceRect.size.height, scale] {
            hasher.combine(value)
        }
        hasher.combine(opacity)
    }
}
