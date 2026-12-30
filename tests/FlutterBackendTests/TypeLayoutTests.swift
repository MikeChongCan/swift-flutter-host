import CHost
import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor
struct TypeLayoutTests {
    private struct Line: Hashable {
        let size, pitch: Int

        init(_ size: Int, _ pitch: Int) {
            self.size = size
            self.pitch = pitch
        }

        init(wire: [UInt8]) {
            let sizeBits = wire.prefix(4).enumerated().reduce(UInt32(0)) { bits, byte in
                bits | UInt32(byte.element) << (8 * byte.offset)
            }
            size = Int(Float(bitPattern: sizeBits))
            pitch = size + Int(wire[8] >> 2)
        }
    }

    @Test func usesStyleSpecificSizesAndLinePitchAtLargeText() {
        let measurer = FixedText()
        var measured = Set<Line>()
        measurer.metrics = { bytes in
            measured.insert(Line(wire: bytes))
            return TextSize(width: 50, height: 20, firstBaseline: 16, lineHeight: 22)
        }
        let size = CGSize(width: 393, height: 752)
        let session = Session(id: 1, measurer: measurer, size: size, pixelRatio: 2, time: 0, phase: .active) {
            ViewGraph(rootView: VStack {
                Text("Summary").font(.title2)
                Text("Status").font(.body)
                Text("Date").font(.footnote)
                Text("Notes").font(.caption)
            }, backend: $0)
        }
        defer { session.tearDown() }
        session.frame(time: 1, size: size, pixelRatio: 2)
        #expect(measured == Set([Line(22, 28), Line(17, 22), Line(13, 18), Line(12, 16)]))

        measured.removeAll()
        var metrics = sf_view_metrics()
        metrics.font_scale = 33.0 / 17
        session.setMetrics(metrics)
        session.frame(time: 2, size: size, pixelRatio: 2)
        // Preferred point sizes and baseline pitches recorded on iOS.
        #expect(measured == Set([Line(39, 47), Line(33, 40), Line(27, 33), Line(26, 32)]))
    }
}
