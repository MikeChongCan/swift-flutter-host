import Foundation
import SwiftUIUIKit
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func fontFeatureBitsAreIndependent() {
        let digits = UIFont.monospacedDigitSystemFont(ofSize: 18, weight: .medium)
        let descriptor = digits.fontDescriptor.addingAttributes([
            .featureSettings: [[UIFontDescriptor.FeatureKey.type: kStylisticAlternativesType,
                                .selector: kStylisticAltOneOnSelector]]
        ])
        var output = ByteWriter()
        output.font(Font(UIFont(descriptor: descriptor, size: 0)).resolve())
        #expect(output.bytes[7] == Wire.FontFeature.tabular | Wire.FontFeature.stylisticSetOne)
    }

    @Test func foundationStringsUseTheSameMeasurementBytesAsText() {
        let probe = FixedText()
        let host = Session(id: 3, measurer: probe, size: CGSize(width: 320, height: 480), pixelRatio: 2, time: 100, phase: .active) {
            ViewGraph(rootView: Text("Window"), backend: $0)
        }
        defer { withExtendedLifetime(host) {} }
        var requests: [[UInt8]] = []
        probe.metrics = { bytes in
            requests.append(bytes)
            return TextSize(width: 51.125, height: 19.25, firstBaseline: 15, lineHeight: 20)
        }
        let font = UIFont.monospacedDigitSystemFont(ofSize: 16, weight: .medium)
        let label = "123" as NSString
        let size = label.size(withAttributes: [.font: font, .kern: NSNumber(value: -1.25)])
        #expect(size == CGSize(width: 51.125, height: 19.5))
        var uniform = ByteWriter()
        uniform.text(Text(verbatim: "123").font(Font(font)).kerning(-1.25).resolve(in: EnvironmentValues()))
        #expect(requests == [uniform.bytes])

        let bold = UIFont.monospacedDigitSystemFont(ofSize: 16, weight: .bold)
        let attributed = NSMutableAttributedString(string: "😀42", attributes: [.font: font])
        attributed.addAttributes([.font: bold, .tracking: CGFloat(-0.5)], range: NSRange(location: 2, length: 2))
        let expected = (Text(verbatim: "😀") + Text(verbatim: "42").font(Font(bold)).tracking(-0.5)).font(Font(font))
        var ranges = ByteWriter()
        ranges.text(expected.resolve(in: EnvironmentValues()))
        #expect(attributed.size() == size)
        #expect(requests == [uniform.bytes, ranges.bytes])
    }
}
