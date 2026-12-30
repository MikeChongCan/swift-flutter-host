import Foundation
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct SpatialGestureTests {
    private func pointer(_ id: Int64?, _ phase: PointerEvent.Phase, at x: CGFloat = 7) -> PointerEvent {
        var event = PointerEvent(phase: phase, location: CGPoint(x: x, y: 5), timestamp: 2)
        event.contactID = id
        event.originInSpace = { $0 == .global ? CGPoint(x: 20, y: 10) : .zero }
        return event
    }

    @Test func collectionRetainsIdentityAcrossLiftsAndCancellation() throws {
        var samples: [SpatialEventCollection] = []
        var ends: [SpatialEventCollection] = []
        let gesture = AnyGesture(SpatialEventGesture(coordinateSpace: .global))
            .onChanged { samples.append($0) }.onEnded { ends.append($0) }._makeRecognizer()
        gesture.handle(pointer(1, .began))
        gesture.handle(pointer(2, .began, at: 12))
        gesture.handle(pointer(1, .ended))
        let last = try #require(samples.last)
        let first = try #require(samples.first?.first)
        #expect(last[first.id]?.phase == .ended)
        #expect(last.count == 2)
        let second = try #require(last.dropFirst().first)
        #expect(first.location == CGPoint(x: 27, y: 15))
        #expect(second.location == CGPoint(x: 32, y: 15))
        #expect(second.phase == .active)
        gesture.handle(pointer(1, .moved))
        gesture.handle(pointer(2, .began))
        #expect(samples.count == 3 && ends.isEmpty)
        gesture.handle(pointer(3, .began))
        #expect(samples.last?[first.id] == nil)
        #expect(samples.last?.first?.id == second.id)
        gesture.handle(pointer(nil, .cancelled))
        #expect(ends.count == 1)
        #expect(ends.first?.map(\.phase) == [.cancelled, .cancelled])
        #expect(ends.first?[second.id]?.location == second.location)
    }

    @Test func erasedGesturesUseSeparateRecognizerState() {
        var events: [CGPoint] = []
        let tap = AnyGesture(SpatialTapGesture().map { $0.location })
            .onEnded { events.append($0) }
        let first = tap._makeRecognizer()
        let second = tap._makeRecognizer()
        first.handle(pointer(1, .began))
        second.handle(pointer(2, .began, at: 100))
        first.handle(pointer(1, .cancelled))
        second.handle(pointer(2, .ended, at: 100))
        #expect(events == [CGPoint(x: 100, y: 5)])
    }
}
