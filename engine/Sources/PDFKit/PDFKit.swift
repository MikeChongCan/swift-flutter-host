#if os(Android)
import CoreGraphics
import Foundation
import _SwiftUICore

public enum PDFDisplayBox: Int, Sendable {
    case mediaBox, cropBox, bleedBox, trimBox, artBox
}

public final class PDFDocument {
    private let document: CGPDFDocument
    public var pageCount: Int { document.numberOfPages }

    public init?(data: Data) {
        guard let provider = CGDataProvider(data: data), let document = CGPDFDocument(provider) else { return nil }
        self.document = document
    }

    public init?(url: URL) {
        guard let document = CGPDFDocument(url) else { return nil }
        self.document = document
    }

    /// PDFKit numbers PDF pages starting at 0.
    public func page(at index: Int) -> PDFPage? {
        guard index >= 0, index < pageCount, let page = document.page(at: index + 1) else { return nil }
        return PDFPage(page: page)
    }
}

public final class PDFPage {
    private let page: CGPDFPage

    fileprivate init(page: CGPDFPage) { self.page = page }

    public func bounds(for box: PDFDisplayBox) -> CGRect {
        if box != .cropBox { UnsupportedNotes.shared.add("PDFPage.bounds: Android supplies display bounds for \(box)") }
        return page._displayBounds
    }

    public func draw(with box: PDFDisplayBox, to context: CGContext) {
        if box != .cropBox { UnsupportedNotes.shared.add("PDFPage.draw: Android draws the display box for \(box)") }
        context.drawPDFPage(page)
    }

    public var string: String? {
        guard page._canReadText else {
            UnsupportedNotes.shared.add("PDFPage.string: embedded PDF text requires Android 15")
            return nil
        }
        return page._text()
    }

    /// The Android text layer provides line bounds. A rectangle through a line selects that full line.
    public func selection(for rect: CGRect) -> PDFSelection? {
        guard page._canReadText else {
            UnsupportedNotes.shared.add("PDFPage.selection: embedded PDF text requires Android 15")
            return nil
        }
        guard let lines = page._textLines(), lines.allSatisfy({ $0.bounds != nil }) else {
            UnsupportedNotes.shared.add("PDFPage.selection: Android could not locate all text lines")
            return nil
        }
        let selected = lines.compactMap { line -> PDFSelection.Line? in
            guard let bounds = line.bounds, rect.intersects(bounds) else { return nil }
            if !rect.contains(bounds) { UnsupportedNotes.shared.add("PDFPage.selection: Android selects whole lines") }
            return PDFSelection.Line(text: line.text, bounds: bounds)
        }
        return selected.isEmpty ? nil : PDFSelection(page: self, lines: selected)
    }
}

public final class PDFSelection {
    fileprivate struct Line {
        let text: String
        let bounds: CGRect
    }

    private let page: PDFPage
    private let lines: [Line]

    fileprivate init(page: PDFPage, lines: [Line]) {
        self.page = page
        self.lines = lines
    }

    public var string: String? { lines.map(\.text).joined(separator: "\n") }

    public func selectionsByLine() -> [PDFSelection] {
        lines.map { PDFSelection(page: page, lines: [$0]) }
    }

    public func bounds(for page: PDFPage) -> CGRect {
        guard page === self.page else { return .zero }
        return lines.reduce(CGRect.null) { $0.union($1.bounds) }
    }
}
#endif
