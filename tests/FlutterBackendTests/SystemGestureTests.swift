import Foundation
import Observation
import Testing
@testable import FlutterBackend
import _SwiftUICore

@MainActor @Observable private final class SystemGestureModel {
    var edges: Edge.Set = [.top, .leading]
    var direction = LayoutDirection.leftToRight
    var shown = true
}

extension SessionTests {
    @Test func systemGestureEdgesFollowTheEnvironmentAndViewLifetime() throws {
        struct Content: View {
            let model: SystemGestureModel
            var body: some View {
                if model.shown {
                    Color.red.frame(width: 28, height: 72)
                        .defersSystemGestures(on: model.edges)
                        .environment(\.layoutDirection, model.direction)
                }
            }
        }
        let model = SystemGestureModel()
        let host = session(Content(model: model))
        defer { host.tearDown() }
        let initial = frame(host, 100)
        let id = try #require(initial.systemGestureEdges.keys.first)
        #expect(initial.systemGestureEdges == [id: 3])
        #expect(initial.kinds[id] == .container)
        #expect(initial.frames[id] == CGSize(width: 28, height: 72))

        model.direction = .rightToLeft
        #expect(frame(host, 101).systemGestureEdges == [id: 9])
        model.edges = []
        let cleared = frame(host, 102)
        #expect(cleared.kinds[id] == .container)
        #expect(cleared.systemGestureEdges.isEmpty)
        model.edges = .horizontal
        #expect(frame(host, 103).systemGestureEdges == [id: 10])
        model.shown = false
        #expect(frame(host, 104).destroyed.contains(id))
    }
}
