import Testing
import SwiftUIHeadless
import _SwiftUICore

@MainActor
struct SystemGestureTests {
    @Test func backendsWithoutGestureExclusionReportOnlyNonemptyRequests() {
        let backend = HeadlessBackend(interfaceFamily: .phone)
        let graph = ViewGraph(rootView: VStack {
            Text("Default").defersSystemGestures(on: [])
            Text("Gesture").defersSystemGestures(on: .trailing)
        }, backend: backend, proposedSize: ProposedViewSize(width: 150, height: 150))
        graph.update()
        #expect(backend.unsupported == ["defersSystemGestures: requires the Android Flutter host"])
        #expect(backend.root.allDescendants.compactMap(\.text) == ["Default", "Gesture"])
    }
}
