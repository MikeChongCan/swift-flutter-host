import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

private struct Replacing: View {
    @State private var visible = false

    var body: some View {
        VStack {
            Button("Change") {
                withAnimation(.linear(duration: 1)) { visible.toggle() }
            }
            if visible {
                Text("Detail").transition(BlurReplaceTransition(configuration: .upUp))
            }
        }
    }
}

extension SessionTests {
    @Test func blurReplacementAnimatesTheWholeContentAndRestoresItAtRest() throws {
        let host = session(Replacing())
        defer { host.tearDown() }
        let button = try #require(frame(host, 100).buttons.first)
        host.handle(.primary, node: button, a: 0)
        let inserted = frame(host, 100.1)
        #expect(inserted.reports.isEmpty)
        let surface = try #require(inserted.transitionBlurs.first?.key)
        #expect(inserted.transitionBlurs[surface] == 8)
        #expect(inserted.presentationScale[surface] == 0.8)
        let moving = frame(host, 100.6)
        let intermediate = try #require(moving.transitionBlurs[surface])
        #expect(intermediate > 0 && intermediate < 8)
        let settled = frame(host, 101.7)
        #expect(settled.kinds[surface] == .container)
        host.handle(.primary, node: button, a: 0)
        _ = frame(host, 102)
        let removed = frame(host, 102.5)
        #expect((removed.transitionBlurs[surface] ?? 0) > 0)
        #expect((removed.presentationScale[surface] ?? 0) > 1)
    }
}
