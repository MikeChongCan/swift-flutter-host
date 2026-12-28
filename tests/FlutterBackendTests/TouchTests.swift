import Foundation
import Testing
@testable import _SwiftUICore
@testable import FlutterBackend

extension SessionTests {
    @Test func holdAndReleaseAreSeparateAndCancellationUnwindsPressing() throws {
        var events = [String]()
        let host = session(Color.red.onLongPressGesture(minimumDuration: 0.35, maximumDistance: 15,
            perform: { events.append("held") }, onPressingChanged: { events.append(String($0)) }))
        host.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        let batch = Batch(host.takeBatch() ?? [])
        let id = try #require(batch.kinds.first { $0.value == .touch }?.key)
        func send(_ code: Double, _ x: Double = 1) {
            host.handle(.accessibilityAction, node: id, a: code, b: x, c: 20)
        }
        send(-40)
        send(-41, 17)
        send(-44)
        #expect(events == ["true", "false"])
        send(-40)
        send(-43)
        #expect(events.suffix(2) == ["true", "false"])
        send(-40)
        send(-44)
        #expect(events.last == "held")
        send(-42)
        #expect(events.suffix(3) == ["true", "held", "false"])
        let index = try #require(batch.spoken[id]?.actions.firstIndex { $0.contains("Long press") })
        send(Double(index))
        #expect(events.filter { $0 == "held" }.count == 2)
    }

    @Test func cancellingDragResetsGestureState() throws {
        struct Screen: View {
            @GestureState var active = false
            var body: some View {
                Text(active ? "tracking" : "idle")
                    .gesture(DragGesture(minimumDistance: 5).updating($active) { _, state, _ in state = true })
            }
        }
        let host = session(Screen())
        func draw(_ time: Double) -> Batch {
            host.frame(time: time, size: CGSize(width: 300, height: 600), pixelRatio: 2)
            return Batch(host.takeBatch() ?? [])
        }
        let id = try #require(draw(100).kinds.first { $0.value == .touch }?.key)
        host.handle(.accessibilityAction, node: id, a: -40)
        host.handle(.accessibilityAction, node: id, a: -41, b: 20)
        #expect(draw(101).texts.values.contains("tracking"))
        host.handle(.accessibilityAction, node: id, a: -43)
        #expect(draw(102).texts.values.contains("idle"))
    }
}

extension SessionTests {
    @Test func disabledTouchStillUnwindsGestureState() throws {
        struct Screen: View {
            @GestureState var active = false
            var body: some View {
                Text(active ? "tracking" : "idle")
                    .gesture(DragGesture(minimumDistance: 0).updating($active) { _, state, _ in state = true },
                             isEnabled: !active)
            }
        }
        let host = session(Screen())
        func draw(_ time: Double) -> Batch {
            host.frame(time: time, size: CGSize(width: 300, height: 600), pixelRatio: 2)
            return Batch(host.takeBatch() ?? [])
        }
        let id = try #require(draw(100).kinds.first { $0.value == .touch }?.key)
        host.handle(.accessibilityAction, node: id, a: -40)
        let disabled = draw(101)
        #expect(disabled.kinds[id] == .container)
        #expect(disabled.texts.values.contains("tracking"))
        host.handle(.accessibilityAction, node: id, a: -43)
        #expect(draw(102).texts.values.contains("idle"))
    }

    @Test func pinchSurvivesHoldUntilFingerLifts() throws {
        var values: [CGFloat] = []
        let host = session(Color.red.gesture(LongPressGesture().simultaneously(with:
            MagnifyGesture().onChanged { values.append($0.magnification) })))
        host.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        let id = try #require(Batch(host.takeBatch() ?? []).kinds.first { $0.value == .touch }?.key)
        func send(_ phase: Double, _ x: Double) {
            host.handle(.accessibilityAction, node: id, a: phase, b: x, c: 0)
        }
        send(-40, 20)
        send(-45, 25)
        send(-44, 20)
        send(-46, 1.5)
        #expect(values == [1.5])
        send(-48, 20)
        send(-46, 2)
        #expect(values == [1.5])
        send(-42, 20)
    }
}

extension SessionTests {
    @Test func largePreviewDuringHoldOnly() throws {
        let view = Text("small").accessibilityShowsLargeContentViewer { Text("expanded") }
        let ordinary = session(view)
        ordinary.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        #expect(!Batch(ordinary.takeBatch() ?? []).kinds.values.contains(.touch))
        let host = session(view.dynamicTypeSize(.accessibility1))
        func draw(_ time: Double) -> Batch {
            host.frame(time: time, size: CGSize(width: 300, height: 600), pixelRatio: 2)
            return Batch(host.takeBatch() ?? [])
        }
        let initial = draw(100)
        let id = try #require(initial.kinds.first { $0.value == .touch }?.key)
        #expect(!initial.texts.values.contains("expanded"))
        host.handle(.accessibilityAction, node: id, a: -40)
        host.handle(.accessibilityAction, node: id, a: -44)
        #expect(draw(101).texts.values.contains("expanded"))
        host.handle(.accessibilityAction, node: id, a: -42)
        #expect(draw(102).operations.contains(.destroy))
    }
}
