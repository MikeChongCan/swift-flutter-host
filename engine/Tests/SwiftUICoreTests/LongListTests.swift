import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
@Suite(.serialized)
struct LongListTests {
    private static let count = 10_000
    private static let size = CGSize(width: 402, height: 480)

    fileprivate final class Lifetime {}
    fileprivate struct WeakLifetime { weak var value: Lifetime? }

    @MainActor @Observable
    fileprivate final class Model {
        var ids = Array(0..<LongListTests.count)
        var swipes: [Int] = []
        var move: (IndexSet, Int)?
        @ObservationIgnored var lifetimes: [WeakLifetime] = []

        func lifetime() -> Lifetime {
            let value = Lifetime()
            lifetimes.append(WeakLifetime(value: value))
            return value
        }
    }

    private struct Row: View {
        let id: Int
        let lifetime: Lifetime

        var body: some View {
            // Clusters expose changes in the estimated size of unseen rows.
            let cluster = id / 23 % 9
            let height = CGFloat(44 + cluster * 19 + (id % 5) * 3)
            Text("Row \(id)").frame(maxWidth: .infinity).frame(height: height)
        }
    }

    private struct Screen: View {
        let model: Model

        var body: some View {
            ScrollViewReader { reader in
                HStack {
                    Button("First") { reader.scrollTo(0, anchor: .top) }
                    Button("Center") { reader.scrollTo(7_841, anchor: .center) }
                    Button("Anchor") { reader.scrollTo(7_841, anchor: .top) }
                    Button("Last") { reader.scrollTo(LongListTests.count - 1, anchor: .bottom) }
                }
                List {
                    ForEach(model.ids, id: \.self) { id in
                        Row(id: id, lifetime: model.lifetime())
                            .listRowInsets(EdgeInsets())
                            .tag("Selection \(id)")
                            .swipeActions { Button("Flag") { model.swipes.append(id) } }
                    }
                    .onMove { source, destination in
                        model.move = (source, destination)
                        model.ids.move(fromOffsets: source, toOffset: destination)
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private func scroll(in host: TestHost) throws -> HeadlessView {
        try #require(host.allViews.first { if case .scrollView = $0.content { true } else { false } })
    }

    private func row(_ id: Int, in host: TestHost) throws -> HeadlessView {
        let label = try #require(host.view(withText: "Row \(id)"))
        return try #require(sequence(first: label, next: { $0.superview }).first { $0.node?.actions.listGesture != nil })
    }

    @Test func unevenRowsFillEachFrameAndScrollToKeepsItsAnchor() throws {
        let model = Model()
        let host = TestHost(Screen(model: model), size: Self.size, interfaceFamily: .phone)
        host.graph.tracer.isRecording = false
        let scroll = try scroll(in: host)

        func checkFrame() {
            let top = scroll.absoluteFrame.minY + scroll.contentOffset.y
            let bottom = top + scroll.frame.height
            let rows = scroll.allDescendants.compactMap { view -> CGRect? in
                guard view.node?.actions.listGesture != nil else { return nil }
                let frame = view.absoluteFrame
                return frame.maxY > top && frame.minY < bottom ? frame : nil
            }.sorted { $0.minY < $1.minY }
            #expect(!rows.isEmpty)
            #expect((rows.first?.minY ?? .infinity) <= top + 1)
            #expect((rows.last?.maxY ?? -.infinity) >= bottom - 1)
            for (a, b) in zip(rows, rows.dropFirst()) { #expect(abs(a.maxY - b.minY) <= 1) }
            #expect(!host.graph.needsUpdate)
        }

        for offset in [0, 470, 1_470, 42_350, 981, 145_420, 17, 214_750, 0] {
            host.scroll(to: CGPoint(x: 0, y: offset))
            checkFrame()
        }

        for (button, id, anchor) in [("Center", 7_841, 0.5), ("Last", Self.count - 1, 1.0), ("First", 0, 0.0), ("Center", 7_841, 0.5)] {
            host.tap(button)
            let frame = try row(id, in: host).absoluteFrame
            let rowPoint = frame.minY + frame.height * anchor
            let viewportPoint = scroll.absoluteFrame.minY + scroll.contentOffset.y + scroll.frame.height * anchor
            #expect(abs(rowPoint - viewportPoint) <= 1, "\(button) drifted \(rowPoint - viewportPoint) points")
            checkFrame()
        }
    }

    @Test func scrollingReleasesRowGraphsAndUsesBoundedWork() throws {
        let model = Model()
        let host = TestHost(Screen(model: model), size: Self.size, interfaceFamily: .phone)
        host.graph.tracer.isRecording = false
        let scroll = try scroll(in: host)
        var peakVisits = 0
        for page in 1...160 {
            host.graph.tracer.resetCounters()
            host.scroll(to: CGPoint(x: 0, y: page * 1_100))
            peakVisits = max(peakVisits, host.graph.tracer.counters.listElementVisits)
            #expect(scroll.allDescendants.filter { $0.node?.actions.listGesture != nil }.count < 24)
        }
        let retained = model.lifetimes.count { $0.value != nil }
        print("GATE G3 info rows-built=\(model.lifetimes.count) retained=\(retained) peak-visits=\(peakVisits)")
        #expect(model.lifetimes.count > 400)
        #expect(retained < 290)
        #expect(peakVisits < 600)
    }

    @Test func scrollingUpKeepsAnOverlappingMeasuredRowInPlace() throws {
        let host = TestHost(Screen(model: Model()), size: Self.size, interfaceFamily: .phone)
        let scroll = try scroll(in: host)
        host.tap("Anchor")
        let oldOffset = scroll.contentOffset.y
        let top = try row(7_841, in: host).absoluteFrame.minY - oldOffset
        #expect(host.view(withText: "Row 7840") == nil)
        host.scroll(to: CGPoint(x: 0, y: oldOffset - 2))
        let next = try row(7_841, in: host).absoluteFrame.minY - scroll.contentOffset.y
        #expect(abs(next - top - 2) <= 1, "The same row should move two points, moved \(next - top)")
    }

    @Test func aShortMinimumDoesNotBuildHundredsOfProvisionalRows() {
        let model = Model()
        _ = TestHost(Screen(model: model).environment(\.defaultMinListRowHeight, 1),
                     size: Self.size, interfaceFamily: .phone)
        #expect(model.lifetimes.count < 30)
    }

    @Test func swipeAndReorderUseDataIndicesAfterAJump() throws {
        let model = Model()
        let host = TestHost(Screen(model: model), size: Self.size, interfaceFamily: .phone)
        host.tap("Center")
        let source = try row(7_841, in: host)
        let next = try row(7_842, in: host)
        let gesture = try #require(source.node?.actions.listGesture)
        #expect(gesture.flags & 34 == 34)
        gesture.handle(0, translation: .zero)
        gesture.handle(2, translation: CGSize(width: -500, height: 0))
        host.flush()
        #expect(model.swipes == [7_841])

        let distance = next.absoluteFrame.midY - source.absoluteFrame.midY + 3
        gesture.handle(3, translation: .zero)
        gesture.handle(5, translation: CGSize(width: 0, height: distance))
        host.flush()
        #expect(model.move?.0 == IndexSet(integer: 7_841))
        #expect(model.move?.1 == 7_843)
        #expect(Array(model.ids[7_840...7_843]) == [7_840, 7_842, 7_841, 7_843])
    }
}
