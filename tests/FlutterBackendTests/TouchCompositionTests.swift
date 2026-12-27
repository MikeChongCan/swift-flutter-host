import Foundation
import Testing
@testable import _SwiftUICore
@testable import FlutterBackend

extension SessionTests {
    private func touchBatch(_ host: Session) -> Batch {
        host.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        return Batch(host.takeBatch() ?? [])
    }

    @Test func separateHoldTimersSurviveDifferentTolerances() throws {
        var fired = [Int]()
        let gesture = LongPressGesture(minimumDuration: 0.2, maximumDistance: 5).onEnded { _ in fired.append(1) }
            .simultaneously(with: LongPressGesture(minimumDuration: 1, maximumDistance: 20).onEnded { _ in fired.append(2) })
        let host = session(Color.red.gesture(gesture))
        let batch = touchBatch(host)
        let id = try #require(batch.kinds.first { $0.value == .touch }?.key)
        host.handle(.accessibilityAction, node: id, a: -40, b: 40, c: 30)
        host.handle(.accessibilityAction, node: id, a: -44, b: 40, c: 30)
        #expect(fired == [1])
        host.handle(.accessibilityAction, node: id, a: -49, b: 1, c: 20)
        #expect(fired == [1, 2])
        host.handle(.accessibilityAction, node: id, a: -42, b: 40, c: 30)
        host.handle(.accessibilityAction, node: id, a: -40, b: 40, c: 30)
        host.handle(.accessibilityAction, node: id, a: -41, b: 50, c: 30)
        host.handle(.accessibilityAction, node: id, a: -49, b: 1, c: 20)
        #expect(fired == [1, 2, 2])
    }

    @Test func unrepresentableHoldDurationsReportUnsupported() {
        for duration in [Double.infinity, Double.greatestFiniteMagnitude] {
            let batch = touchBatch(session(Color.red.gesture(LongPressGesture(minimumDuration: duration))))
            #expect(batch.reports.contains { $0.contains("minimumDuration") })
        }
    }

    @Test func subviewExclusionReportsUnsupported() {
        let batch = touchBatch(session(VStack {
            Color.red.onTapGesture {}.gesture(DragGesture(), including: .gesture)
            Color.green.onTapGesture {}.simultaneousGesture(DragGesture(), including: .none)
            Color.blue.onTapGesture {}.highPriorityGesture(DragGesture(), including: .gesture)
        }))
        #expect(batch.reports.filter { $0.contains("GestureMask") }.count == 3)
    }

    @Test func composedGesturesKeepTheirCoordinateSpaces() throws {
        var tap: CGPoint?
        var drag: CGPoint?
        let gesture = SpatialTapGesture(coordinateSpace: .global).onEnded { tap = $0.location }
            .exclusively(before: DragGesture(coordinateSpace: .local).onEnded { drag = $0.location })
        let host = session(Color.red.gesture(gesture).frame(width: 100, height: 100))
        let batch = touchBatch(host)
        let id = try #require(batch.kinds.first { $0.value == .touch }?.key)
        host.handle(.accessibilityAction, node: id, a: -40, b: 5, c: 6)
        host.handle(.accessibilityAction, node: id, a: -42, b: 5, c: 6)
        #expect(tap == CGPoint(x: 105, y: 256))
        host.handle(.accessibilityAction, node: id, a: -40, b: 5, c: 6)
        host.handle(.accessibilityAction, node: id, a: -41, b: 25, c: 6)
        host.handle(.accessibilityAction, node: id, a: -42, b: 25, c: 6)
        #expect(drag == CGPoint(x: 25, y: 6))
    }

    @Test func spokenActionsTargetOnlyRequestedGesture() throws {
        var fired = [String]()
        let press = LongPressGesture().onEnded { _ in fired.append("hold") }
        let drag = DragGesture().onEnded { _ in fired.append("drag") }
        let host = session(Color.red.gesture(press.exclusively(before: drag)))
        let batch = touchBatch(host)
        let id = try #require(batch.kinds.first { $0.value == .touch }?.key)
        let index = try #require(batch.spoken[id]?.actions.firstIndex { $0.contains("Drag right") })
        host.handle(.accessibilityAction, node: id, a: Double(index))
        #expect(fired == ["drag"])
        let double = TapGesture(count: 2).onEnded { fired.append("double") }
        let next = session(Color.red.gesture(press.exclusively(before: double)))
        let other = touchBatch(next)
        let otherID = try #require(other.kinds.first { $0.value == .touch }?.key)
        let hold = try #require(other.spoken[otherID]?.actions.firstIndex { $0.contains("Long press") })
        next.handle(.accessibilityAction, node: otherID, a: Double(hold))
        #expect(fired == ["drag", "hold"])
    }
}
