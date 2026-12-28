import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func replacementShrinksBeforeSwitchingAndRestoresThePresentation() throws {
        struct Control: View {
            @State var checked = false
            var body: some View {
                Button { checked.toggle() } label: {
                    Image(systemName: checked ? "star.fill" : "circle")
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
            }
        }
        let host = session(Control())
        func step(_ time: Double) -> Batch {
            host.frame(time: time, size: CGSize(width: 200, height: 300), pixelRatio: 2)
            return Batch(host.takeBatch() ?? [])
        }
        let first = step(100)
        #expect(first.symbols.count == 1)
        #expect(!first.reports.contains("Image: contentTransition"))
        #expect(!host.requestFrame())
        host.handle(.primary, node: try #require(first.buttons.first), a: 0)
        #expect(step(101).symbols.isEmpty)
        #expect(host.requestFrame())
        let small = try #require(step(101.05).presentations.last)
        #expect(small[1] > 0 && small[1] < 1 && small[1] == small[2])
        let changed = step(101.12)
        #expect(changed.symbols.first?.glyph == "star")
        #expect(changed.symbols.first?.isFilled == true)
        #expect(host.requestFrame())
        let restored = try #require(step(101.3).presentations.last)
        #expect(restored.prefix(3) == [1, 1, 1])
        #expect(!host.requestFrame())
    }
}
