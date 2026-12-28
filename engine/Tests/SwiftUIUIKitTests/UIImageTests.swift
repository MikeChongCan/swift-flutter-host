import CoreGraphics
import Foundation
import SwiftUIHeadless
@testable import SwiftUIUIKit
import Testing
@testable import _SwiftUICore

/// `UnsupportedNotes` and the windows are shared by the whole process, so these tests run one after the other.
@MainActor @Suite(.serialized) enum Shared {
    /// The engine lays out on the main thread only. `swift test` off Apple platforms runs the main actor on another one.
    #if canImport(ObjectiveC)
    nonisolated static let canShowViews = true
    #else
    nonisolated static let canShowViews = false
    #endif

    static func notes(_ action: () -> Void) -> [String] {
        _ = UnsupportedNotes.shared.take()
        action()
        return UnsupportedNotes.shared.take()
    }
}

extension Shared {
    @MainActor @Suite struct UIImageTests {
        // 3 x 2 pixels.
        private let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAEElEQVR4nGP4z8AARAgKABv1Af+Oy8YUAAAAAElFTkSuQmCC")!

        /// The parts of a JPEG file up to its size: 640 wide, 480 high.
        private func jpeg(orientation: UInt8?) -> Data {
            var bytes: [UInt8] = [0xFF, 0xD8]
            if let orientation {
                let tiff: [UInt8] = Array("MM".utf8) + [0, 42, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, orientation, 0, 0, 0, 0, 0, 0]
                bytes += [0xFF, 0xE1, 0, UInt8(8 + tiff.count)] + Array("Exif".utf8) + [0, 0] + tiff
            }
            // A table first; a thumbnail's size inside of it must not count.
            bytes += [0xFF, 0xC4, 0, 6, 0xFF, 0xC0, 0, 9]
            return Data(bytes + [0xFF, 0xC0, 0, 17, 8, 0x01, 0xE0, 0x02, 0x80, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1])
        }

        @Test func cameraOrientation() {
            let orientations: [UIImage.Orientation] = [.up, .upMirrored, .down, .downMirrored, .leftMirrored, .right, .rightMirrored, .left]
            for (index, expected) in orientations.enumerated() {
                let image = UIImage(data: jpeg(orientation: UInt8(index + 1)))
                #expect(image?.imageOrientation == expected)
                #expect(image?.size.width == (index < 4 ? 640 : 480))
            }
        }

        @Test func theSizeComesFromTheFile() {
            #expect(UIImage(data: png)?.size == CGSize(width: 3, height: 2))
            #expect(UIImage(data: png)?.scale == 1)
            #expect(UIImage(data: png, scale: 2)?.size == CGSize(width: 1.5, height: 1))
            #expect(UIImage(data: png, scale: 2)?.scale == 2)
            #expect(UIImage(data: png, scale: .nan) == nil)
            #expect(UIImage(data: jpeg(orientation: nil))?.size == CGSize(width: 640, height: 480))
            #expect(UIImage(data: jpeg(orientation: 3))?.size == CGSize(width: 640, height: 480))
            #expect(UIImage(data: jpeg(orientation: 6))?.size == CGSize(width: 480, height: 640))
            #expect(UIImage(data: Data("GIF89a".utf8) + [5, 0, 7, 0])?.size == CGSize(width: 5, height: 7))
            #expect(UIImage(data: Data("RIFF\0\0\0\0WEBPVP8X".utf8) + [10, 0, 0, 0, 0, 0, 0, 0, 99, 0, 0, 49, 0, 0])?.size == CGSize(width: 100, height: 50))
            // A part of a larger buffer.
            #expect(UIImage(data: (Data([1, 2, 3]) + png).dropFirst(3))?.size == CGSize(width: 3, height: 2))
        }

        @Test func whatIsNoImageGivesNil() {
            #expect(UIImage(data: Data()) == nil)
            #expect(UIImage(data: Data("hello".utf8)) == nil)
            // Cut off at each place.
            for length in 0..<jpeg(orientation: 6).count - 15 { #expect(UIImage(data: jpeg(orientation: 6).prefix(length)) == nil) }
            for length in 0..<24 { #expect(UIImage(data: png.prefix(length)) == nil) }
        }

        @Test(.enabled(if: Shared.canShowViews)) func anImageKeepsItsPlaceInTheView() {
            let image = UIImage(data: jpeg(orientation: nil))!
            let host = TestHost(size: CGSize(width: 1000, height: 1000)) { ViewGraph(rootView: Image(uiImage: image), backend: $0) }
            defer { withExtendedLifetime(host) {} }
            guard case .platform(let shown) = Image(uiImage: image).source else { Issue.record("not a platform image"); return }
            #expect(shown.size == CGSize(width: 640, height: 480))
            guard case .system("heart") = Image(uiImage: UIImage(systemName: "heart")!).source else { Issue.record("not a symbol"); return }
        }

        @Test func whatNeedsPixelsIsReported() {
            let image = UIImage(data: png)!
            var file: Data?, pixels: CGImage?, drawn: UIImage?, heic: UIImage?
            #expect(Shared.notes { file = image.jpegData(compressionQuality: 0.8) } == ["UIImage.jpegData"])
            #expect(Shared.notes { pixels = image.cgImage } == ["UIImage.cgImage"])
            #expect(Shared.notes {
                let format = UIGraphicsImageRendererFormat.default()
                format.scale = 2
                drawn = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 20), format: format).image { _ in image.draw(in: .zero) }
            } == ["UIGraphicsImageRenderer", "UIImage.draw"])
            #expect(Shared.notes { heic = UIImage(data: Data([0, 0, 0, 24]) + Data("ftypheic".utf8)) } == ["UIImage(data:) with HEIC"])
            #expect(file == nil && pixels == nil && heic == nil)
            #expect(drawn?.size == CGSize(width: 10, height: 20) && drawn?.scale == 2)
        }
    }
}
