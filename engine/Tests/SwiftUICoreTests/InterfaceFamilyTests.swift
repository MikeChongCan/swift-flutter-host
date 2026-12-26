import Foundation
import SwiftUIHeadless
import Testing
import _SwiftUICore

@MainActor
struct InterfaceFamilyTests {
    private struct Probe: View {
        @Environment(\.interfaceFamily) var family

        var body: some View {
            Color.blue.frame(width: family == .phone ? 10 : 20, height: 10)
        }
    }

    @Test func backendChoosesFamilyPerGraph() {
        let desktop = HeadlessBackend()
        let phone = HeadlessBackend(interfaceFamily: .phone)
        let first = ViewGraph(rootView: Probe(), backend: desktop)
        let second = ViewGraph(rootView: Probe(), backend: phone)
        first.update()
        second.update()
        first.setProposedSize(ProposedViewSize(width: 100, height: 200))
        first.update()
        #expect(first.rootFrame.width == 20)
        #expect(second.rootFrame.width == 10)
    }
}
