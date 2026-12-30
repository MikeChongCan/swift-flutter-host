import Foundation
import Testing
@testable import FlutterBackend
@testable import _SwiftUICore

extension SessionTests {
    private struct SizeLabel: View {
        @Environment(\.horizontalSizeClass) var horizontal
        @Environment(\.verticalSizeClass) var vertical

        var body: some View {
            Text((horizontal == .compact ? "narrow" : "wide") + (vertical == .compact ? "-short" : "-tall"))
        }
    }

    @Test(arguments: [(375, 830, "narrow-tall"), (1280, 830, "wide-tall"), (600, 479, "wide-short")])
    func windowSizeClassesWithoutOverrides(width: Int, height: Int, expected: String) {
        let initial = CGSize(width: width, height: height)
        let host = Session(id: 1, measurer: FixedText(), size: initial, pixelRatio: 3, time: 100, phase: .active) {
            ViewGraph(rootView: SizeLabel(), backend: $0)
        }
        defer { host.tearDown() }
        host.frame(time: 100, size: initial, pixelRatio: 3)
        let text = Batch(host.takeBatch() ?? []).texts.values
        #expect(text.contains(expected))
        let resized = CGSize(width: 599, height: 480)
        host.frame(time: 101, size: resized, pixelRatio: 3)
        #expect(host.graph._environment.horizontalSizeClass == .compact)
        #expect(host.graph._environment.verticalSizeClass == .regular)
        if width >= 600 {
            let afterResize = Batch(host.takeBatch() ?? []).texts.values
            #expect(afterResize.contains("narrow-tall"))
        }
    }
}
