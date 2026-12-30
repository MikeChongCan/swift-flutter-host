import Foundation
import SwiftUIHeadless
import Testing

@MainActor
struct NamedLayoutAndGestureTests {
    @Test func anyLayoutUsesGridTracksAndExplicitSpacing() throws {
        var grid = GridLayout(alignment: .topLeading)
        #expect(grid.horizontalSpacing == nil && grid.verticalSpacing == nil)
        grid.horizontalSpacing = 10
        grid.verticalSpacing = 6
        let host = TestHost(AnyLayout(grid) {
            GridRow {
                Text("A").frame(width: 20, height: 20, alignment: .leading)
                Text("B").frame(width: 40, height: 20, alignment: .leading)
            }
            GridRow {
                Text("C").frame(width: 20, height: 20, alignment: .leading)
                Text("D").frame(width: 40, height: 20, alignment: .leading)
            }
        })
        let a = try #require(host.view(withText: "A")).absoluteFrame
        let b = try #require(host.view(withText: "B")).absoluteFrame
        let c = try #require(host.view(withText: "C")).absoluteFrame
        let d = try #require(host.view(withText: "D")).absoluteFrame
        #expect(b.minX - a.minX == 30 && c.minY - a.minY == 26)
        #expect(d.minX == b.minX && d.minY == c.minY)
    }

    @Test func optionalGestureStateAcceptsEitherResetForm() {
        let a = GestureState<CGSize?>(resetTransaction: Transaction(animation: .linear))
        let b = GestureState<CGSize?>(reset: { _, transaction in transaction.disablesAnimations = true })
        #expect(a.wrappedValue == nil && b.wrappedValue == nil)
    }

    @Test(arguments: [true, false])
    func namedGestureUpdatesAndResetsItsState(cancelled: Bool) throws {
        final class Reset { var values: [Int] = [] }
        struct Page: View {
            @GestureState var value: Int
            init(log: Reset) {
                _value = GestureState(wrappedValue: 0) { final, transaction in
                    log.values.append(final)
                    transaction.disablesAnimations = true
                }
            }
            var body: some View {
                Text("Drag \(value)").gesture(
                    GestureStateGesture(base: DragGesture(minimumDistance: 1), state: $value) { drag, count, transaction in
                        count = Int(drag.translation.width)
                        transaction.isContinuous = true
                    }
                )
            }
        }
        let log = Reset()
        let host = TestHost(Page(log: log))
        let actions = host.allViews.compactMap { $0.node?.actions.pointer }
        let pointer = try #require(actions.first)
        pointer(PointerEvent(phase: .began, location: .zero, timestamp: 0))
        pointer(PointerEvent(phase: .moved, location: CGPoint(x: 24, y: 0), timestamp: 0.1))
        host.flush()
        #expect(host.texts == ["Drag 24"])
        pointer(PointerEvent(phase: cancelled ? .cancelled : .ended, location: CGPoint(x: 24, y: 0), timestamp: 0.2))
        host.flush()
        #expect(host.texts == ["Drag 0"])
        #expect(log.values == [24])
    }
}
