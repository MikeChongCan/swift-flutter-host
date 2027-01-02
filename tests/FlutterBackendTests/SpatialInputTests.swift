import Foundation
import Testing
@testable import _SwiftUICore
@testable import FlutterBackend

extension SessionTests {
    @Test func spatialInputTracksDeviceModifiersAndPose() throws {
        var changes = [SpatialEventCollection](), ends = [SpatialEventCollection]()
        let gesture = AnyGesture(SpatialEventGesture()).onChanged { changes.append($0) }.onEnded { ends.append($0) }
        let host = session(Color.red.gesture(gesture))
        let batch = frame(host, 100)
        let id = try #require(batch.spatial.first)
        #expect(batch.reports.isEmpty)
        host.handle(.pointerSample, node: id, a: .nan)
        host.handle(.pointerSample, node: id, a: -1)
        host.handle(.pointerSample, node: id, a: Double(1 << 40))
        host.handle(.pointerSample, node: id, a: 256, b: .infinity)
        #expect(changes.isEmpty)
        host.handle(.pointerSample, node: id, a: 256, b: 4, c: 5)
        // Contact 4, command and shift, stylus.
        let pen = Double(4 << 8 | 9 << 4 | 2 << 2)
        host.handle(.stylusPose, node: id, a: pen, b: -0.25, c: 1.2)
        host.handle(.pointerSample, node: id, a: pen, b: 20, c: 30)
        let sample = try #require(changes.last)
        #expect(sample.count == 2 && sample.first?.kind == .touch)
        let stylus = try #require(sample.dropFirst().first)
        #expect(stylus.kind == .pencil && stylus.modifierKeys == [.shift, .command])
        #expect(stylus.inputDevicePose?.altitude.radians == 1.2)
        #expect(stylus.inputDevicePose?.azimuth.radians == -0.25)
        #expect(stylus.location == CGPoint(x: 20, y: 30))
        host.handle(.pointerSample, node: id, a: 258, b: 4, c: 5)
        #expect(changes.last?.first?.phase == .ended && ends.isEmpty)
        host.handle(.pointerSample, node: id, a: pen + 1, b: 21, c: 33)
        #expect(changes.last?[stylus.id]?.inputDevicePose == nil)
        host.handle(.pointerSample, node: id, a: pen + 3, b: 21, c: 33)
        #expect(ends.count == 1 && ends.first?.count == 1)
        #expect(ends.first?[stylus.id]?.phase == .cancelled)
    }

    @Test func spatialInputMappedGestureKeepsTheSecondContact() throws {
        var counts = [Int]()
        let host = session(Color.red.gesture(SpatialEventGesture().map { $0.count }.onChanged { counts.append($0) }))
        let id = try #require(frame(host, 100).spatial.first)
        for value in [256, 512, 258, 513, 514] {
            host.handle(.pointerSample, node: id, a: Double(value))
        }
        #expect(counts == [1, 2, 2, 1])
    }

    @Test func spatialInputSimultaneousTapFollowsOnlyFirstFinger() throws {
        var snapshots = [Int](), taps = 0, finishes = 0
        let gesture = SpatialEventGesture().onChanged { snapshots.append($0.count) }
            .simultaneously(with: TapGesture().onEnded { taps += 1 })
            .onEnded { _ in finishes += 1 }
        let host = session(Color.red.gesture(gesture))
        let id = try #require(frame(host, 100).spatial.first)
        for value in [256, 512, 515, 768, 258] {
            host.handle(.pointerSample, node: id, a: Double(value))
        }
        #expect(snapshots == [1, 2, 2, 2, 2])
        #expect(taps == 1 && finishes == 0)
        host.handle(.pointerSample, node: id, a: 770)
        #expect(taps == 1 && finishes == 1)
    }

    @Test func combinedTapsPreserveTheDeviceForFilteredChildren() throws {
        var pencil = 0, all = 0
        let gesture = TapGesture(inputKinds: .pencil).onEnded { pencil += 1 }
            .simultaneously(with: TapGesture().onEnded { all += 1 })
        let host = session(Color.red.gesture(gesture))
        let batch = frame(host, 100)
        #expect(batch.reports.isEmpty)
        let id = try #require(batch.inputKinds.first { $0.value == 15 }?.key)
        for kind in [0, 2] {
            host.handle(.pointerSample, node: id, a: Double(256 | (kind << 2)), b: 7, c: 4)
            host.handle(.accessibilityAction, node: id, a: -42, b: 7, c: 4)
        }
        #expect(pencil == 1 && all == 2)
    }

    @Test func aTimedHoldPassesItsDeviceToTheNextGesture() throws {
        var pencil = 0
        let gesture = LongPressGesture(minimumDuration: 0.2)
            .sequenced(before: TapGesture(inputKinds: .pencil).onEnded { pencil += 1 })
        let host = session(Color.red.gesture(gesture))
        let id = try #require(frame(host, 100).inputKinds.first { $0.value == 15 }?.key)
        for kind in [0, 2] {
            host.handle(.pointerSample, node: id, a: Double(256 | (kind << 2)), b: 7, c: 4)
            host.handle(.accessibilityAction, node: id, a: -44, b: 7, c: 4)
            host.handle(.accessibilityAction, node: id, a: -42, b: 7, c: 4)
        }
        #expect(pencil == 1)
    }

    @Test func spatialInputFilteredTapAndLongPressAreDeliveredOnce() throws {
        var points = [CGPoint](), events = [String]()
        let host = session(Color.red
            .onTapGesture(inputKinds: [.pointer, .pencil]) { points.append($0) }
            .onLongPressGesture(minimumDuration: 0.25, inputKinds: .directTouch,
                perform: { events.append("held") }, onPressingChanged: { events.append(String($0)) }))
        let batch = frame(host, 100)
        let tap = try #require(batch.inputKinds.first { $0.value == 12 }?.key)
        let hold = try #require(batch.inputKinds.first { $0.value == 1 }?.key)
        #expect(batch.reports.isEmpty)
        for kind in [0, 1, 2, 3] {
            let down = Double(256 | (kind << 2))
            host.handle(.pointerSample, node: tap, a: down, b: 7, c: 4)
            host.handle(.accessibilityAction, node: tap, a: -42, b: 7, c: 4)
            host.handle(.pointerSample, node: hold, a: down, b: 7, c: 4)
            host.handle(.accessibilityAction, node: hold, a: -44, b: 7, c: 4)
            host.handle(.accessibilityAction, node: hold, a: -42, b: 7, c: 4)
        }
        #expect(points == [CGPoint(x: 7, y: 4), CGPoint(x: 7, y: 4)])
        #expect(events == ["true", "held", "false"])
    }
}
