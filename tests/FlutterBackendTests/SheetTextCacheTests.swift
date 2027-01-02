import CHost
import Foundation
import Testing
@testable import FlutterBackend
@_spi(FlutterBackend) @testable import _SwiftUICore

extension SessionTests {
    @Test func formMeasurementsFollowHostMetrics() throws {
        let size = CGSize(width: 390, height: 800)
        let meter = FixedText()
        let session = Session(id: 1, measurer: meter, size: size, pixelRatio: 2, time: 0, phase: .active) {
            ViewGraph(rootView: Text(verbatim: "Notes"), backend: $0)
        }
        defer { session.tearDown() }
        session.frame(time: 1, size: size, pixelRatio: 2)
        let id = try #require(Batch(session.takeBatch() ?? []).texts.keys.first)
        guard case .text(let text) = session.backend.node(id)?.content else { Issue.record("Missing text"); return }
        let backend = session.backend
        func probe() -> CGSize { backend.measureText(text, proposal: .unspecified) }
        #expect(probe().height == 20)
        meter.count = 0
        var reserved = text
        reserved.minimumLines = 3
        #expect(backend.measureText(reserved, proposal: .unspecified).height == 60)
        #expect(meter.count == 0)
        for width: CGFloat in [0, -2, 0, 35, 35] {
            _ = backend.measureText(text, proposal: ProposedViewSize(width: width, height: nil))
        }
        #expect(meter.count == 2)
        session.frame(time: 2, size: size, pixelRatio: 2)
        _ = backend.measureText(text, proposal: ProposedViewSize(width: 35, height: 30))
        #expect(meter.count == 2)

        // Keep the resolved font and the string fixed: only the host changes.
        func checkInvalidation(_ change: () -> Void) {
            let count = meter.count
            change()
            _ = probe()
            _ = probe()
            #expect(meter.count == count + 1)
        }
        checkInvalidation { session.setLocale("fr-CA") }
        checkInvalidation { session.setLocale("de-AT") }
        var metrics = sf_view_metrics()
        metrics.font_scale = 2
        checkInvalidation { session.setMetrics(metrics) }
        checkInvalidation { session.handle(.fontsChanged, node: 0, a: 0) }
        let count = meter.count
        session.setMetrics(metrics)
        session.setLocale("de-AT")
        _ = probe()
        #expect(meter.count == count)
        meter.fixedWidth = 78
        session.frame(time: 3, size: size, pixelRatio: 3)
        #expect(probe().width == 78)
        var larger = text
        larger.font.size += 1
        meter.fixedWidth = 93
        #expect(backend.measureText(larger, proposal: .unspecified).width == 93)
        #expect(probe().width == 78)
    }
}
