import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct ClipStyleTests {
    @Test func unsupportedClipOptionsReportAtRenderingTime() {
        let host = TestHost(VStack {
            Color.red.clipShape(Circle(), style: FillStyle(eoFill: true, antialiased: false))
            Color.blue.clipped()
        })
        #expect(host.backend.unsupported.sorted() == ["clipShape: disabling antialiasing", "clipShape: even-odd winding"])
    }

    @Test func animatedClipKeepsItsFillRule() {
        let style = FillStyle(eoFill: true, antialiased: false)
        let start = Circle().path(in: CGRect(x: 0, y: 0, width: 20, height: 20)).withClipStyle(style)
        let end = Circle().path(in: CGRect(x: 0, y: 0, width: 40, height: 40)).withClipStyle(style)
        let middle = Path.interpolate(start, end, 0.5)
        #expect(middle._usesEvenOddFill && !middle._isAntialiased)
        #expect(middle.elements != start.elements && middle.elements != end.elements)
    }
}
