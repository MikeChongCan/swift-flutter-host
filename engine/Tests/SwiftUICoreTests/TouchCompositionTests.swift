import Foundation
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct TouchCompositionTests {
    private func event(_ phase: PointerEvent.Phase, at time: Double, x: CGFloat = 0) -> PointerEvent {
        var event = PointerEvent(phase: phase, location: CGPoint(x: x, y: 0), timestamp: time)
        event.hostTimed = true
        return event
    }

    @Test func sequenceAdvertisesOnlyFirstStage() {
        for minimum in [CGFloat(0), 10] {
            let sequence = LongPressGesture().sequenced(before: DragGesture(minimumDistance: minimum))._makeRecognizer()
            #expect(sequence.requirements.drag == nil)
            #expect(sequence.requirements.hold == 0.5)
            sequence.handle(event(.began, at: 1))
            sequence.handle(event(.moved, at: 1.1, x: 11))
            #expect(sequence.state == .failed)
        }
    }

    @Test func simultaneousHoldsRespectIndividualDeadlines() {
        var fired = [Int]()
        let both = LongPressGesture(minimumDuration: 0.2).onEnded { _ in fired.append(1) }
            .simultaneously(with: LongPressGesture(minimumDuration: 1).onEnded { _ in fired.append(2) })
            ._makeRecognizer()
        both.handle(event(.began, at: 0))
        var deadline = event(.moved, at: 0.2)
        deadline.holdDeadline = true
        both.handle(deadline)
        #expect(fired == [1])
        deadline.timestamp = 1
        both.handle(deadline)
        #expect(fired == [1, 2])
    }

    @Test func negativeThresholdsActivateImmediately() {
        let drag = DragGesture(minimumDistance: -1)._makeRecognizer()
        let hold = LongPressGesture(minimumDuration: -0.5)._makeRecognizer()
        #expect(drag.requirements.drag == 0)
        #expect(hold.requirements.hold == 0)
        drag.handle(event(.began, at: 0))
        #expect(drag.state == .active)
    }

    @Test func exclusiveTripleDefersDoubleUntilTimeout() {
        var fired = [Int]()
        let choice = TapGesture(count: 3).onEnded { fired.append(3) }
            .exclusively(before: TapGesture(count: 2).onEnded { fired.append(2) })
        let first = choice._makeRecognizer()
        first.handle(event(.began, at: 1))
        first.handle(event(.ended, at: 1.05))
        let second = choice._makeRecognizer()
        second.resume(from: first)
        second.handle(event(.began, at: 1.1))
        second.handle(event(.ended, at: 1.15))
        #expect(fired.isEmpty)
        second.tapTimeout()
        #expect(fired == [2])
    }

    @Test func nestedTimeoutReachesExclusiveGesture() {
        var fired = 0
        let choice = TapGesture(count: 2).exclusively(before: TapGesture().onEnded { fired += 1 })
        let both = choice.simultaneously(with: DragGesture())._makeRecognizer()
        #expect(both.requirements.waitsForMoreTaps)
        both.handle(event(.began, at: 1))
        both.handle(event(.ended, at: 1.05))
        both.tapTimeout()
        #expect(fired == 1)
        #expect(both.state == .ended)
        let sequence = choice.sequenced(before: DragGesture())._makeRecognizer()
        #expect(sequence.requirements.waitsForMoreTaps)
        sequence.handle(event(.began, at: 2))
        sequence.handle(event(.ended, at: 2.05))
        sequence.tapTimeout()
        #expect(fired == 2)
    }
}
