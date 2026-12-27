import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func sheetDragEventsAreScopedToTheSheetAndRespectCancellation() throws {
        struct Screen: View {
            @State var shown = true
            var body: some View {
                Button("Open") { shown = true }
                    .sheet(isPresented: $shown) { Text("Sheet") }
            }
        }
        let host = session(Screen())
        func frame(_ time: Double) -> Batch {
            host.frame(time: time, size: CGSize(width: 300, height: 600), pixelRatio: 2)
            return Batch(host.takeBatch() ?? [])
        }
        let first = frame(100)
        let sheet = try #require(first.kinds.first { $0.value == .sheet }?.key)
        let button = try #require(first.buttons.first)
        #expect(first.reports.isEmpty)
        _ = frame(101)
        for id in [button, sheet] {
            host.handle(.accessibilityAction, node: id, a: -50)
            host.handle(.accessibilityAction, node: id, a: -51, b: 500)
            host.handle(.accessibilityAction, node: id, a: -53)
            host.handle(.accessibilityAction, node: id, a: -52, b: 500)
            _ = frame(102)
            #expect(host.graph.canGoBack)
        }
        host.handle(.accessibilityAction, node: sheet, a: -50)
        host.handle(.accessibilityAction, node: sheet, a: -52, b: 500)
        _ = frame(103)
        #expect(!host.graph.canGoBack)
    }
}
