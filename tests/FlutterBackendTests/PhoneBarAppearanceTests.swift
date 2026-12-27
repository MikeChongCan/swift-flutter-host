import CHost
import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func phoneToolbarUsesBarAppearanceFromFirstFrame() throws {
        let host = session(NavigationStack {
            Text("Page")
                .navigationTitle("Home")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Add", systemImage: "plus") {}
                    }
                }
                // The toolbar site stays light even when its enclosing bar is dark.
                .environment(\.colorScheme, .light)
        })
        var metrics = sf_view_metrics()
        metrics.font_scale = 1
        for (index, dark) in [true, false, true].enumerated() {
            metrics.is_dark = dark ? 1 : 0
            host.setMetrics(metrics)
            host.frame(time: 100 + Double(index), size: CGSize(width: 300, height: 600), pixelRatio: 2)
            let batch = Batch(try #require(host.takeBatch()))
            let faces = batch.shapes.filter { $0.size == CGSize(width: 44, height: 44) }
            #expect(faces.compactMap(\.fill) == [dark ? 0xFF1F_1F1F : 0xFFF4_F4F8])
            #expect(faces.compactMap(\.stroke) == [dark ? 0x12FF_FFFF : 0x1A00_0000])
            #expect(batch.reports.isEmpty)
            #expect(batch.symbols.map(\.color) == [dark ? 0xFFFF_FFFF : 0xFF00_0000])
        }
    }
}
