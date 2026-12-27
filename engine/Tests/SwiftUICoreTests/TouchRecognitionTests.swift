import Foundation
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct TouchRecognitionTests {
    private func event(_ phase: PointerEvent.Phase, _ x: CGFloat, at time: Double = 1) -> PointerEvent {
        var event = PointerEvent(phase: phase, location: CGPoint(x: x, y: 10), timestamp: time)
        event.hostTimed = true
        return event
    }

    @Test func dragStartsAtMinimumAndProjectsVelocity() throws {
        var changes = [DragGesture.Value]()
        let drag = DragGesture(minimumDistance: 20).onChanged { changes.append($0) }._makeRecognizer()
        drag.handle(event(.began, 1))
        drag.handle(event(.moved, 20, at: 1.25))
        #expect(changes.isEmpty)
        drag.handle(event(.moved, 21, at: 1.5))
        let value = try #require(changes.first)
        #expect(value.translation.width == 20)
        #expect(value.velocity.width == 4)
        #expect(value.predictedEndTranslation.width == 21)
    }

    @Test func simultaneousEndsOnceWithBothValues() {
        var results = [Bool]()
        let both = TapGesture().simultaneously(with: SpatialTapGesture())
            .onEnded { results.append($0.first != nil && $0.second?.location.x == 5) }._makeRecognizer()
        both.handle(event(.began, 5))
        both.handle(event(.ended, 5))
        #expect(results == [true])
    }

    @Test func holdDeadlineStartsSecondGestureAndCancelResets() {
        var changes = [CGFloat]()
        var resets = 0
        let sequence = LongPressGesture().sequenced(before: DragGesture(minimumDistance: 1))
            .onChanged { if case .second(_, let drag?) = $0 { changes.append(drag.translation.width) } }
            ._makeRecognizer()
        sequence.resetHandlers.append { resets += 1 }
        sequence.handle(event(.began, 0))
        var deadline = event(.moved, 2, at: 1.5)
        deadline.holdDeadline = true
        sequence.handle(deadline)
        sequence.handle(event(.moved, 20, at: 1.6))
        sequence.handle(event(.cancelled, 20, at: 1.7))
        #expect(changes == [18])
        #expect(resets == 1)
    }
}

extension TouchRecognitionTests {
    @Test func exclusiveDoubleTapDefersSingleUntilTimeout() {
        var results: [String] = []
        let choice = TapGesture(count: 2).exclusively(before: TapGesture()).onEnded {
            switch $0 {
            case .first: results.append("double")
            case .second: results.append("single")
            }
        }
        let one = choice._makeRecognizer()
        one.handle(event(.began, 1))
        one.handle(event(.ended, 1))
        #expect(results.isEmpty)
        one.tapTimeout()
        #expect(results == ["single"])
        let first = choice._makeRecognizer()
        first.handle(event(.began, 1))
        first.handle(event(.ended, 1))
        let second = choice._makeRecognizer()
        second.resume(from: first)
        second.handle(event(.began, 1, at: 1.1))
        second.handle(event(.ended, 1, at: 1.2))
        second.tapTimeout()
        #expect(results == ["single", "double"])
    }
}
