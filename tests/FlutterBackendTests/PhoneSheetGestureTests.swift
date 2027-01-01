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
        func frame(_ time: Double) -> [UInt8] {
            host.frame(time: time, size: CGSize(width: 402, height: 874), pixelRatio: 3)
            return host.takeBatch() ?? []
        }
        host.handle(.displayCorner, node: 0, a: 64)
        let first = Batch(frame(100) + frame(101))
        let (id, expansion) = try #require(first.sheetExpansion.first)
        #expect(expansion > 300)
        #expect(first.scrolls.values.contains { $0.offset == .zero })
        #expect(first.frames[id]?.width == 386)
        #expect(first.kinds[id] == .unevenGlassSheet)
        #expect(abs((first.sheetGlassRadii[id] ?? 0) - 40 * 386 / 402) < 0.001)
        #expect(abs((first.sheetBottomRadii[id] ?? 0) - 56 * 386 / 402) < 0.001)

        // The drag region is already in scene points. Only its contents
        // retain the full-width layout that the transform then fits to it.
        func descendants(_ parent: Int32) -> [Int32] {
            (first.children[parent] ?? []).flatMap { [$0] + descendants($0) }
        }
        let identity = CGSize(width: 1, height: 1)
        let scaled = try #require(descendants(id).first { node in
            guard let scale = first.scales[node] else { return false }
            return scale != identity
        })
        let scale = try #require(first.scales[scaled])
        #expect(first.frames[scaled]?.width == 402)
        #expect(abs(scale.width - 386.0 / 402.0) < 0.001)
        #expect(abs(scale.height - 386.0 / 402.0) < 0.001)

        host.handle(.accessibilityAction, node: id, a: -50)
        host.handle(.accessibilityAction, node: id, a: -51, b: -300)
        let dragged = Batch(frame(102))
        #expect((dragged.frames[id]?.height ?? 0) > 650)
        host.handle(.accessibilityAction, node: id, a: -52, b: -300)
        let settled = Batch(frame(103) + frame(104))
        #expect(settled.sheetExpansion[id] == 0)
        #expect(settled.kinds[id] == .sheet)
        #expect((settled.frames[id] ?? dragged.frames[id])?.width == 402)
        #expect((settled.scales[scaled] ?? dragged.scales[scaled]) == identity)
    }

    @Test func reducedTransparencyKeepsPartialSheetGeometryWithoutGlass() throws {
        struct Screen: View {
            @State var shown = true
            @State var reduced = true
            var body: some View {
                Text("Page").sheet(isPresented: $shown) {
                    Button("Toggle") { reduced.toggle() }.presentationDetents([.medium, .large])
                }.environment(\.accessibilityReduceTransparency, reduced)
            }
        }
        let host = session(Screen())
        defer { host.tearDown() }
        func frame(_ time: Double) -> [UInt8] {
            host.frame(time: time, size: CGSize(width: 402, height: 874), pixelRatio: 3)
            return host.takeBatch() ?? []
        }
        let batch = Batch(frame(100) + frame(101))
        let (id, expansion) = try #require(batch.sheetExpansion.first)
        #expect(expansion > 300)
        #expect(batch.frames[id]?.width == 386)
        #expect(batch.kinds[id] == .sheet)
        #expect(batch.sheetGlassRadii[id] == nil)
        // The dismissing scrim can also receive a primary action.
        var button = try #require(batch.texts.first { $0.value == "Toggle" }?.key)
        while !batch.buttons.contains(button) {
            button = try #require(batch.children.first { $0.value.contains(button) }?.key)
        }
        host.handle(.primary, node: button, a: 0)
        let restored = Batch(frame(102) + frame(103))
        #expect(host.graph.canGoBack)
        #expect(restored.sheetGlassRadii[id] != nil)
    }

    @Test func customBackgroundKeepsPartialSheetOffTheGlassWire() throws {
        struct Screen: View {
            @State var shown = true
            var body: some View {
                Text("Page").sheet(isPresented: $shown) {
                    Text("Card")
                        .presentationDetents([.medium, .large])
                        .presentationBackground(Color.yellow)
                }
            }
        }
        let host = session(Screen())
        func frame(_ time: Double) -> [UInt8] {
            host.frame(time: time, size: CGSize(width: 402, height: 874), pixelRatio: 3)
            return host.takeBatch() ?? []
        }
        let batch = Batch(frame(100) + frame(101))
        let (id, expansion) = try #require(batch.sheetExpansion.first)
        #expect(expansion > 300)
        #expect(batch.kinds[id] == .sheet)
        #expect(batch.sheetGlassRadii[id] == nil)
    }
}
