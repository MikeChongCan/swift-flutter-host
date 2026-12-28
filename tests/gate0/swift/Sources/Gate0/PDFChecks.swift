#if os(Android)
import CHost
import CoreGraphics
import Foundation
import PDFKit
import SwiftUIUIKit

@_cdecl("gate0_check_pdf")
public func checkPDF() {
    var passed = 0
    var total = 0
    func check(_ name: String, _ ok: Bool, _ value: String) {
        total += 1
        if ok { passed += 1 }
        sf_log("GATE pdf \(name) \(ok ? "PASS" : "FAIL") \(value)")
    }

    let bytes = samplePDF()
    let document = PDFDocument(data: bytes)
    let graphicsDocument = CGDataProvider(data: bytes).flatMap(CGPDFDocument.init)
    check("reject-invalid", PDFDocument(data: Data("not a document".utf8)) == nil, "invalid data")
    check("page-count", document?.pageCount == 2 && graphicsDocument?.numberOfPages == 2, "\(document?.pageCount ?? -1)")
    check("page-indices", document?.page(at: -1) == nil && document?.page(at: 2) == nil
          && graphicsDocument?.page(at: 0) == nil && graphicsDocument?.page(at: 3) == nil, "valid ranges 0..<2 and 1...2")

    let first = document?.page(at: 0)
    let bounds = first?.bounds(for: .cropBox)
    let rotated = document?.page(at: 1)?.bounds(for: .cropBox)
    check("sizes-and-rotation", bounds?.size == CGSize(width: 96, height: 64)
          && rotated?.size == CGSize(width: 60, height: 80), "\(String(describing: bounds?.size)), \(String(describing: rotated?.size))")

    let context = CGContext(data: nil, width: 192, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    context?.setFillColor(CGColor.white)
    context?.fill(CGRect(x: 0, y: 0, width: 192, height: 128))
    context?.scaleBy(x: 2, y: 2)
    if let context { first?.draw(with: .cropBox, to: context) }
    let rendered = context?.makeImage()
    check("pdfkit-pixels", sample(rendered, x: 30, y: 98) == [255, 0, 0, 255]
          && sample(rendered, x: 160, y: 30) == [0, 0, 255, 255], "red bottom left, blue top right")

    let preview = graphicsDocument?.page(at: 1).map { page in
        let size = page.getBoxRect(.cropBox).size
        let format = UIGraphicsImageRendererFormat(for: UITraitCollection(displayScale: 2))
        return UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            UIColor(red: 0, green: 1, blue: 0, alpha: 1).setFill()
            drawing.fill(CGRect(origin: .zero, size: size))
            drawing.cgContext.translateBy(x: 0, y: size.height)
            drawing.cgContext.scaleBy(x: 1, y: -1)
            drawing.cgContext.drawPDFPage(page)
        }
    }
    let previewImage = preview?.cgImage
    check("uikit-pixels", previewImage?.width == 192 && previewImage?.height == 128
          && sample(previewImage, x: 30, y: 98) == [255, 0, 0, 255]
          && sample(previewImage, x: 160, y: 30) == [0, 0, 255, 255]
          && sample(previewImage, x: 180, y: 112) == [0, 255, 0, 255], "colored page marks and green background")

    if let graphicsDocument, graphicsDocument._canReadText {
        let body = first?.string
        let lines = bounds.flatMap { first?.selection(for: $0)?.selectionsByLine() } ?? []
        check("embedded-text", body?.contains("Hello PDF") == true && document?.page(at: 1)?.string == nil,
              "text on page 1 only")
        let line = lines.first
        let box = first.flatMap { line?.bounds(for: $0) }
        check("line-bounds", lines.count == 1 && line?.string == "Hello PDF"
              && box.map { $0.minY >= 25 && $0.maxY <= 50 && $0.width > 20 } == true, "\(String(describing: box))")
    } else {
        check("text-unavailable", first != nil && first?.string == nil, "Android below API 35 uses OCR for page text")
    }
    sf_log("GATE pdf DONE \(passed)/\(total)")
}

private func sample(_ image: CGImage?, x: Int, y: Int) -> [UInt8] {
    let pixel = CGRect(x: x, y: y, width: 1, height: 1)
    return image?.cropping(to: pixel)?._rgbaBytes() ?? []
}

private func samplePDF() -> Data {
    func stream(_ body: String) -> String {
        "<< /Length \(body.utf8.count) >>\nstream\n\(body)\nendstream"
    }
    let objects = [
        "<< /Type /Catalog /Pages 2 0 R >>",
        "<< /Type /Pages /Kids [3 0 R 4 0 R] /Count 2 >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 96 64] /Resources << /Font << /F1 5 0 R >> >> /Contents 6 0 R >>",
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 80 60] /Rotate 90 /Contents 7 0 R >>",
        "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        stream("1 0 0 rg 4 4 22 22 re f\n0 0 1 rg 68 38 24 22 re f\n0 0 0 rg BT /F1 10 Tf 20 34 Td (Hello PDF) Tj ET"),
        stream("0 1 0 rg 0 0 80 60 re f"),
    ]
    var pdf = "%PDF-1.4\n"
    var offsets: [Int] = []
    for (index, object) in objects.enumerated() {
        offsets.append(pdf.utf8.count)
        pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
    }
    let xref = pdf.utf8.count
    let count = objects.count + 1
    pdf += "xref\n0 \(count)\n0000000000 65535 f \n"
    for offset in offsets { pdf += String(format: "%010d 00000 n \n", offset) }
    pdf += "trailer\n<< /Size \(count) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n"
    return Data(pdf.utf8)
}
#endif
