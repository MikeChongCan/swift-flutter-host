import Foundation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor
struct GestureSourceTests {
    @Test func simultaneousContactsRouteToMatchingRecognizer() throws {
        var pencil = 0
        var touch = 0
        let gesture = SimultaneousGesture(
            TapGesture(inputKinds: .pencil).onEnded { pencil += 1 },
            TapGesture(inputKinds: .directTouch).onEnded { touch += 1 }
        )
        let host = TestHost(Text("Target").gesture(gesture))
        let actions = try #require(host.allViews.first { $0.node?.actions.touch != nil }?.node?.actions)
        #expect(actions.touch?().inputKinds == [.pencil, .directTouch])
        let pointer = try #require(actions.pointer)
        func tap(_ kind: GestureInputKinds) {
            for phase in [PointerEvent.Phase.began, .ended] {
                var event = PointerEvent(phase: phase, location: .zero, timestamp: 0)
                event.inputKind = kind
                pointer(event)
            }
        }
        tap(.pointer)
        #expect(pencil == 0 && touch == 0)
        tap(.pencil)
        #expect(pencil == 1 && touch == 0)
        tap(.directTouch)
        #expect(pencil == 1 && touch == 1)
    }

    @Test func compositionPreservesInputAndThresholds() {
        let drag = DragGesture(minimumDistance: 18, inputKinds: .directTouch)
        let hold = LongPressGesture(minimumDuration: 2, inputKinds: .pencil)
        let sequence = SequenceGesture(hold, drag)
        #expect(sequence.first.minimumDuration == 2 && sequence.second.minimumDistance == 18)
        let requirements = sequence._makeRecognizer().requirements
        #expect(requirements.inputKinds == .pencil)
        #expect(requirements.following.first?.inputKinds == .directTouch)
        let pair = ExclusiveGesture(SpatialTapGesture(count: 2, inputKinds: .pointer), drag)
        #expect(pair.first.count == 2 && pair.second.minimumDistance == 18)
        #expect(pair._makeRecognizer().requirements.inputKinds == [.pointer, .directTouch])
        let pinch = SimultaneousGesture(MagnifyGesture(inputKinds: .indirectTouch), RotateGesture(inputKinds: .directTouch))
        #expect(pinch.first._makeRecognizer().requirements.inputKinds == .indirectTouch)
        #expect(pinch.second._makeRecognizer().requirements.inputKinds == .directTouch)
    }
}

extension GestureSourceTests {
    @Test func pinchSamplesTrackRelativeAnchorAndBothVelocities() throws {
        var scales: [MagnifyGesture.Value] = []
        var angles: [RotateGesture.Value] = []
        let gesture = MagnifyGesture().onChanged { scales.append($0) }
            .simultaneously(with: RotateGesture().onChanged { angles.append($0) })
        let host = TestHost(Color.blue.frame(width: 100, height: 80).gesture(gesture), interfaceFamily: .phone)
        let pointer = try #require(host.allViews.first { $0.node?.actions.touch != nil }?.node?.actions.pointer)
        let start = CGPoint(x: 25, y: 60)
        let now = Date()
        pointer(.init(phase: .began, location: start, timestamp: 0))
        for (time, scale, angle) in [(1.0, 1.25, 10.0), (1.5, 1.75, 25.0)] {
            pointer(.init(phase: .moved, location: start, timestamp: time, pinch: .init(magnification: scale, degrees: angle, startLocation: start)))
        }
        let scale = try #require(scales.last)
        let angle = try #require(angles.last)
        #expect(scale.startAnchor == UnitPoint(x: 0.25, y: 0.75))
        #expect(scale.startAnchor == angle.startAnchor)
        #expect(scale.velocity == 1 && abs(angle.velocity.degrees - 30) < 0.001)
        #expect(scale.time >= now && angle.time >= now)
    }
}
