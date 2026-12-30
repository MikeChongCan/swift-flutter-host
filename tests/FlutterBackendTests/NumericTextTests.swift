import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test(arguments: ["CAT", "١٢", "Cafe\u{301}", "𝟜"])
    func numericTransitionsCarryLabelsAndUnicodeThroughAnRTLParagraph(label: String) throws {
        struct Counter: View {
            let label: String
            @State var changed = false
            var body: some View {
                VStack {
                    Text(verbatim: changed ? label + "!" : label)
                        .contentTransition(.numericText(countsDown: true))
                        .writingDirection(strategy: .layoutBased)
                        .environment(\.layoutDirection, .rightToLeft)
                    Button("Change") { withAnimation(.linear(duration: 4)) { changed.toggle() } }
                }
            }
        }
        let host = session(Counter(label: label))
        defer { host.tearDown() }
        func sample(_ time: Double) -> Batch {
            host.frame(time: time, size: CGSize(width: 300, height: 600), pixelRatio: 2)
            return Batch(host.takeBatch() ?? [])
        }
        let first = sample(100)
        #expect(!first.reports.contains("Text: contentTransition"))
        #expect(first.textFlags[label] == Wire.TextFlag.rightToLeft)
        host.handle(.primary, node: try #require(first.buttons.first), a: 0)
        let changed = sample(101)
        #expect(changed.digitActions == [2])
        #expect(changed.texts.values.contains(label + "!"))
        #expect(sample(101.325).digitProgress == [0.5])
        #expect(sample(102).digitActions == [3])
    }

    @Test func redactedTextCannotRevealValuesThroughARoll() {
        let host = session(Text("123").contentTransition(.numericText()).redacted(reason: .placeholder))
        defer { host.tearDown() }
        host.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        let batch = Batch(host.takeBatch() ?? [])
        #expect(batch.reports.contains("Text: contentTransition"))
        #expect(batch.digitActions.isEmpty)
        #expect(!batch.texts.values.contains("123"))
    }
}
