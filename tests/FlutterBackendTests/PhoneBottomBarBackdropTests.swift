import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

extension SessionTests {
    @Test func phoneBottomBarFiltersOnlyInsideEachAction() throws {
        var actions: [String] = []
        let host = session(NavigationStack {
            ScrollView {
                VStack {
                    ForEach(0..<40) { row in Text("Line \(row)") }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { actions.append("Close") } }
                ToolbarItem(placement: .bottomBar) { Button("Sort") { actions.append("Sort") } }
                ToolbarItem(placement: .bottomBar) {
                    Button("Add", systemImage: "plus") { actions.append("Add") }
                }
            }
        }.environment(\.colorScheme, .dark))
        defer { host.tearDown() }
        let batch = frame(host, 100)
        #expect(batch.reports.isEmpty)
        #expect(!batch.scrolls.isEmpty)
        #expect(batch.buttons.count == 3)
        // A bar material samples the live backdrop and adds no press target.
        try #require(batch.glassSurfaces.count == 2)
        #expect(batch.glassSurfaces.allSatisfy { $0.variant & 0xbf == 0x85 && $0.flags & 4 == 0 })
        let surfaces = batch.kinds.filter { $0.value == .glassSurface }.map(\.key)
        func contains(_ node: Int32, _ child: Int32) -> Bool {
            (batch.children[node] ?? []).contains { $0 == child || contains($0, child) }
        }
        try #require(surfaces.count == 2)
        for surface in surfaces {
            let button = try #require(batch.buttons.first { contains($0, surface) })
            let size = try #require(batch.frames[button])
            #expect(size.height == 44)
            #expect(batch.frames[surface] == size)
            host.handle(.primary, node: button, a: 0)
        }
        #expect(actions.sorted() == ["Add", "Sort"])
    }
}
