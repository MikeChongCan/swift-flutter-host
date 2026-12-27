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

    @Test func groupedListSheetReportsExpansionUntilLarge() throws {
        struct Screen: View {
            @State var shown = true
            var body: some View {
                Text("Page").sheet(isPresented: $shown) {
                    List { ForEach(0..<40) { index in Text("Row \(index)") } }
                        .presentationDetents([.medium, .large])
                }
            }
        }
        let host = session(Screen())
        func frame(_ time: Double) -> Batch {
            host.frame(time: time, size: CGSize(width: 402, height: 874), pixelRatio: 3)
            let bytes = host.takeBatch() ?? []
            return Batch(bytes)
        }
        let first = frame(100)
        let next = frame(101)
        let id = try #require(first.sheetExpansion.keys.first)
        let expansion = try #require(next.sheetExpansion[id] ?? first.sheetExpansion[id])
        #expect(expansion > 300)
        #expect(first.scrolls.values.contains { $0.offset == .zero })
        host.handle(.accessibilityAction, node: id, a: -50)
        host.handle(.accessibilityAction, node: id, a: -51, b: -300)
        let dragged = frame(102)
        #expect((dragged.frames[id]?.height ?? 0) > 650)
        host.handle(.accessibilityAction, node: id, a: -52, b: -300)
        let released = frame(103)
        let settled = frame(104)
        #expect((settled.sheetExpansion[id] ?? released.sheetExpansion[id]) == 0)
    }
}
