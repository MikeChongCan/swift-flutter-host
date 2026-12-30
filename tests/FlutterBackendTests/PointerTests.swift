import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func hoverEntersOnceAndFollowsLocalCoordinatesUntilExit() throws {
        var inside: [Bool] = []
        var points: [HoverPhase] = []
        let host = session(Text("Name").onHover { inside.append($0) }.onContinuousHover { points.append($0) })
        let batch = frame(host, 100)
        #expect(batch.reports.isEmpty && batch.hover.count == 2)
        for id in batch.hover {
            host.handle(.hover, node: id, a: 1, b: 4, c: 5)
            host.handle(.hover, node: id, a: 2, b: 6, c: 7)
            host.handle(.hover, node: id, a: 2, b: .infinity, c: 0)
            host.handle(.hover, node: id, a: 0)
        }
        #expect(inside == [true, false])
        #expect(points == [.active(CGPoint(x: 4, y: 5)), .active(CGPoint(x: 6, y: 7)), .ended])
    }

    @Test func changingHelpDoesNotReplaceAnExplicitHint() throws {
        struct Sample: View {
            @State var changed = false
            var body: some View {
                Button("Run") { changed.toggle() }
                    .help(changed ? "Again" : "Start")
                    .accessibilityHint("Starts a timer")
            }
        }
        let host = session(Sample())
        let first = frame(host, 100)
        let button = try #require(first.buttons.first)
        #expect(first.help.values.first == "Start")
        #expect(first.spoken.values.contains { $0.hint == "Starts a timer" })
        host.handle(.primary, node: button, a: 0)
        #expect(frame(host, 101).help.values.first == "Again")
    }

    @Test func hoverEffectRespectsAncestorsAndCustomStyles() throws {
        struct Lift: CustomHoverEffect {
            func body(content: Content) -> some CustomHoverEffect { content.hoverEffect(.lift) }
        }
        for disabled in [true, false] {
            let host = session(Color.red.hoverEffect(Lift()).hoverEffectDisabled(disabled))
            let first = frame(host, 100)
            let id = try #require(first.hover.first)
            host.handle(.hover, node: id, a: 1)
            let changes = [frame(host, 100.1), frame(host, 101)]
            #expect(changes.flatMap(\.reports).isEmpty)
            #expect(changes.contains { $0.kinds.values.contains(.shadow) || $0.kinds.values.contains(.transform) } == !disabled)
        }
    }
}
