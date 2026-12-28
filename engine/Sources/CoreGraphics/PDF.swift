#if os(Android)
import AndroidMedia
import Foundation

public enum CGPDFBox: Int32, Sendable {
    case mediaBox, cropBox, bleedBox, trimBox, artBox
}

/// A seekable Android PDF document. The last document or page reference closes it.
public final class CGPDFDocument: Sendable {
    private struct Opened: Decodable {
        let id: Int64
        let pageCount: Int
        let canReadText: Bool
    }

    private let id: Int64
    public let numberOfPages: Int
    public let _canReadText: Bool

    public init?(_ provider: CGDataProvider) {
        guard let data = provider.data, let result = AndroidMedia.call("pdf.open", data: data),
              let opened = try? JSONDecoder().decode(Opened.self, from: result) else { return nil }
        id = opened.id
        numberOfPages = opened.pageCount
        _canReadText = opened.canReadText
    }

    public convenience init?(_ url: URL) {
        guard url.isFileURL, let data = try? Data(contentsOf: url), let provider = CGDataProvider(data: data) else { return nil }
        self.init(provider)
    }

    deinit { _ = AndroidMedia.call("pdf.close", ["id": id]) }

    /// Core Graphics numbers PDF pages starting at 1.
    public func page(at pageNumber: Int) -> CGPDFPage? {
        guard pageNumber > 0, pageNumber <= numberOfPages else { return nil }
        let index = pageNumber - 1
        guard let result = call("pdf.page", page: index),
              let dimensions = try? JSONDecoder().decode([Int].self, from: result),
              dimensions.count == 2, dimensions[0] > 0, dimensions[1] > 0 else { return nil }
        return CGPDFPage(document: self, index: index, size: CGSize(width: dimensions[0], height: dimensions[1]))
    }

    fileprivate func call(_ operation: String, page: Int, options: [String: Any] = [:]) -> Data? {
        var request = options
        request["id"] = id
        request["page"] = page
        return withExtendedLifetime(self) { AndroidMedia.call(operation, request) }
    }
}

public final class CGPDFPage: Sendable {
    private let document: CGPDFDocument
    private let index: Int
    public let _displayBounds: CGRect
    public var pageNumber: Int { index + 1 }
    public var _canReadText: Bool { document._canReadText }

    fileprivate init(document: CGPDFDocument, index: Int, size: CGSize) {
        self.document = document
        self.index = index
        self._displayBounds = CGRect(origin: .zero, size: size)
    }

    /// PdfRenderer exposes the normalized bounds of the rendered page in points.
    public func getBoxRect(_ box: CGPDFBox) -> CGRect {
        if box != .cropBox {
            NSLog("CGPDFPage.getBoxRect: Android supplies display bounds for \(box)")
        }
        return _displayBounds
    }

    public func _text() -> String? {
        guard let data = document.call("pdf.text", page: index), !data.isEmpty else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public struct TextLine: Sendable {
        public let text: String
        public let bounds: CGRect?
    }

    public func _textLines() -> [TextLine]? {
        struct NativeLine: Decodable {
            let text: String
            let bounds: [Double]?
        }
        guard let data = document.call("pdf.lines", page: index),
              let lines = try? JSONDecoder().decode([NativeLine].self, from: data) else { return nil }
        return lines.map { line in
            let rect = line.bounds.flatMap { values -> CGRect? in
                guard values.count == 4, values.allSatisfy(\.isFinite), values[2] > 0, values[3] > 0 else { return nil }
                return CGRect(x: values[0], y: values[1], width: values[2], height: values[3])
            }
            return TextLine(text: line.text, bounds: rect)
        }
    }

    fileprivate func raster(width: Int, height: Int) -> CGImage? {
        guard let bytes = document.call("pdf.raster", page: index, options: ["width": width, "height": height]) else { return nil }
        return CGImage._fromRGBA(width: width, height: height, data: bytes)
    }
}

extension CGContext {
    /// Draws a PDF page into this bitmap using the current transform, clip and graphics state.
    /// The intermediate raster has a maximum side of 4096 pixels.
    public func drawPDFPage(_ page: CGPDFPage) {
        let bounds = page._displayBounds
        let transform = ctm
        let rasterWidth = bounds.width * hypot(transform.a, transform.b)
        let rasterHeight = bounds.height * hypot(transform.c, transform.d)
        let longest = max(rasterWidth, rasterHeight)
        guard rasterWidth.isFinite, rasterHeight.isFinite, rasterWidth > 0, rasterHeight > 0 else { return }
        if longest > 4096 { NSLog("CGContext.drawPDFPage: Android PDF raster is limited to 4096 pixels per side") }
        let scale = min(1, 4096 / longest)
        let width = max(1, min(4096, Int((rasterWidth * scale).rounded(.up))))
        let height = max(1, min(4096, Int((rasterHeight * scale).rounded(.up))))
        guard let image = page.raster(width: width, height: height) else {
            NSLog("CGContext.drawPDFPage: Android could not render the page")
            return
        }
        draw(image, in: bounds)
    }
}
#endif
