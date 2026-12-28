#if os(Android)
import CHost
import Foundation
import ImageIO
import SwiftUIUIKit

func checkPictures() async {
    var passed = 0, total = 0
    func check(_ name: String, _ ok: Bool) {
        total += 1
        if ok { passed += 1 }
        sf_log("GATE pictures \(name) \(ok ? "PASS" : "FAIL")")
    }
    defer { sf_log("GATE pictures DONE \(passed)/\(total)") }

    let size = CGSize(width: 192, height: 96)
    let painter = UIGraphicsImageRenderer(size: size)
    let sample = painter.image { context in
        for (index, color) in [(CGFloat(1), CGFloat(0), CGFloat(0)), (0, 1, 0), (0, 0, 1), (1, 1, 0)].enumerated() {
            context.cgContext.setFillColor(red: color.0, green: color.1, blue: color.2, alpha: 1)
            context.fill(CGRect(x: index % 2 * 96, y: index / 2 * 48, width: 96, height: 48))
        }
    }
    check("renderer", colorAtTopLeft(sample.cgImage) == 0 && UIGraphicsGetCurrentContext() == nil)
    let copied = painter.image { _ in sample.draw(in: CGRect(origin: .zero, size: size)) }
    check("uiimage-draw", colorAtTopLeft(copied.cgImage) == 0 && copied.size == size)
    check("bad-input", CGImageSourceCreateWithData(Data([0, 1, 2, 3]), nil) == nil)
    guard let sampleImage = sample.cgImage, let jpeg = sample.jpegData(compressionQuality: 1) else {
        check("fixture", false)
        return
    }

    let destinationData = NSMutableData()
    if let destination = CGImageDestinationCreateWithData(destinationData, "public.png", 1, nil) {
        CGImageDestinationAddImage(destination, sampleImage, nil)
        let finalized = CGImageDestinationFinalize(destination)
        let result = CGImageSourceCreateWithData(destinationData as Data, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        check("destination-png", finalized && !CGImageDestinationFinalize(destination)
              && result?.width == 192 && result?._rgbaData() == sampleImage._rgbaData())
    } else { check("destination-png", false) }

    for (index, expected) in [0, 1, 3, 2, 0, 2, 3, 1].enumerated() {
        let orientation = index + 1
        let input = withOrientation(UInt8(orientation), jpeg)
        let source = CGImageSourceCreateWithData(input, nil)
        let properties = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) }
        let raw = source.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        let turned = source.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, thumbnailOptions(48, transform: true)) }
        check("orientation-\(orientation)", (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue == orientation
              && raw?.width == 192 && raw?.height == 96 && colorAtTopLeft(raw) == 0
              && turned?.width == (orientation >= 5 ? 24 : 48)
              && turned?.height == (orientation >= 5 ? 48 : 24) && colorAtTopLeft(turned) == expected)
    }

    let lying = UIImage(data: withOrientation(6, jpeg))
    let prepared = await lying?.byPreparingForDisplay()
    let thumb = await lying?.byPreparingThumbnail(ofSize: CGSize(width: 24, height: 48))
    check("uiimage-prepare", lying?.size == CGSize(width: 96, height: 192) && lying?.imageOrientation == .right
          && prepared?.imageOrientation == .up && prepared?.size == lying?.size && colorAtTopLeft(prepared?.cgImage) == 2
          && thumb?.size == CGSize(width: 24, height: 48) && colorAtTopLeft(thumb?.cgImage) == 2)

    // A repeatable textured image with enough high frequencies to distinguish JPEG qualities.
    var noise = Data()
    var random: UInt32 = 31
    for _ in 0..<(128 * 128) {
        random = random &* 1_664_525 &+ 1_013_904_223
        noise.append(contentsOf: [UInt8(truncatingIfNeeded: random >> 24), UInt8(truncatingIfNeeded: random >> 16),
                                  UInt8(truncatingIfNeeded: random >> 8), 255])
    }
    let textured = CGImage._fromRGBA(width: 128, height: 128, data: noise).map { UIImage(cgImage: $0) }
    let low = textured?.jpegData(compressionQuality: 0.15)
    let high = textured?.jpegData(compressionQuality: 0.95)
    check("jpeg-quality", low?.starts(with: [0xFF, 0xD8]) == true && high?.starts(with: [0xFF, 0xD8]) == true
          && (low?.count ?? 0) < (high?.count ?? 0))

    let large = CGImageSourceCreateWithData(fiftyMegapixelPNG(), nil)
    let properties = large.flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) }
    let downsampled = large.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, thumbnailOptions(512, transform: true)) }
    check("50mp-thumbnail", (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue == 8192
          && (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue == 6104
          && (510...512).contains(downsampled?.width ?? 0) && (379...382).contains(downsampled?.height ?? 0))

    let heic = Data(base64Encoded: heicFixture)!
    let heicSource = CGImageSourceCreateWithData(heic, nil)
    let heicImage = heicSource.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, thumbnailOptions(16, transform: true)) }
    check("heic-decode", heicSource.flatMap { CGImageSourceGetType($0) } == "public.heic"
          && heicImage?.width == 16 && heicImage?.height == 8 && colorAtTopLeft(heicImage) == 0)

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    do {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let input = folder.appendingPathComponent("sample.heic"), output = folder.appendingPathComponent("sample.jpg")
        try heic.write(to: input)
        let converted = _makeCompatibleJPEG(from: input, to: output)
        let bytes = try? Data(contentsOf: output)
        let result = bytes.flatMap { CGImageSourceCreateWithData($0, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
        check("compatible-jpeg", converted && bytes?.starts(with: [0xFF, 0xD8]) == true
              && result?.width == 32 && result?.height == 16 && colorAtTopLeft(result) == 0)
    } catch { check("compatible-jpeg", false) }
}

private func thumbnailOptions(_ size: Int, transform: Bool) -> [String: Any] {
    [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: size,
     kCGImageSourceCreateThumbnailWithTransform: transform]
}

private func colorAtTopLeft(_ image: CGImage?) -> Int? {
    guard let image else { return nil }
    let data = image._rgbaData()
    let pixel = (image.width * (image.height / 4) + image.width / 4) * 4
    let start = data.startIndex + pixel
    let red = data[start] > 150, green = data[start + 1] > 150, blue = data[start + 2] > 150
    return switch (red, green, blue) {
    case (true, false, false): 0
    case (false, true, false): 1
    case (false, false, true): 2
    case (true, true, false): 3
    default: nil
    }
}

private func withOrientation(_ value: UInt8, _ jpeg: Data) -> Data {
    // JPEG APP1 with one little-endian EXIF IFD entry for the orientation tag.
    let app1: [UInt8] = [0xFF, 0xE1, 0, 34, 69, 120, 105, 102, 0, 0, 73, 73, 42, 0, 8, 0, 0, 0,
                         1, 0, 0x12, 1, 3, 0, 1, 0, 0, 0, value, 0, 0, 0, 0, 0, 0, 0]
    return jpeg.prefix(2) + Data(app1) + jpeg.dropFirst(2)
}

private func fiftyMegapixelPNG() -> Data {
    // A 1-bit black 8192 × 6104 PNG. The zero runs are bytes of its compressed IDAT, not decoded pixels.
    var data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAIAAAABfYAQAAAADJePJqAAAX0klEQVR42uzBAQEAAACAkP6v7ggK")!
    data.append(Data(repeating: 0, count: 4094))
    data.append(Data(base64Encoded: "gNuDQwIAAAAAQf9fu8IG")!)
    data.append(Data(repeating: 0, count: 1967))
    data.append(Data(base64Encoded: "8At9aQABJbX3wgAAAABJRU5ErkJggg==")!)
    return data
}

// A synthetic 32 × 16 red and blue picture in HEIC.
private let heicFixture =
    "AAAAJGZ0eXBoZWljAAAAAG1pZjFNaVBybWlhZk1pSEJoZWljAAABhm1ldGEAAAAAAAAAIWhkbHIAAAAAAAAAAHBpY3QAAAAAAAAAAAAAAAAAAAAA"
    + "JGRpbmYAAAAcZHJlZgAAAAAAAAABAAAADHVybCAAAAABAAAADnBpdG0AAAAAAAEAAAAjaWluZgAAAAAAAQAAABVpbmZlAgAAAAABAABodmMxAAAA"
    + "AOZpcHJwAAAAxWlwY28AAAATY29scm5jbHgAAgACAAaAAAAADGNsbGkAywBAAAAAFGlzcGUAAAAAAAAAIAAAABAAAAAJaXJvdAAAAAAQcGl4aQAA"
    + "AAADCAgIAAAAcWh2Y0MBA3AAAACwAAAAAAAe8AD8/fj4AAALA6AAAQAXQAEMAf//A3AAAAMAsAAAAwAAAwAecCShAAEAI0IBAQNwAAADALAAAAMA"
    + "AAMAHqAUIEHAgwziHuRZVNwICBgCogABAAlEAcBhcshEU2QAAAAZaXBtYQAAAAAAAAABAAEGgQIDBYaEAAAAHmlsb2MAAAAARAAAAQABAAAAAQAA"
    + "AboAAABGAAAAAW1kYXQAAAAAAAAAVgAAAEIoAa+jVyq0//zhP/9DesvIUcZH/85nyPyndL/V7///nVL3HPuAZ//db/3yaGr2L8fQPp1F1T/l7u"
    + "v8exPtKlfqscA="
#endif
