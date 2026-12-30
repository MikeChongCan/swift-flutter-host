#if canImport(AppKit)
import AppKit
import SwiftUI
import Testing
@testable import SwiftUIAppKit

@MainActor
struct WindowToolbarPriorityTests {
    @Test func nativeItemsKeepRelativeVisibilityRanks() throws {
        let host = GraphHostingView(makeGraph: { backend in
            ViewGraph(rootView: Text("Library").toolbar {
                ToolbarItem { Button("Archive") {} }.visibilityPriority(.low)
                ToolbarItem { Button("Rename") {} }.visibilityPriority(.init(higherThan: .low))
                ToolbarItem { Button("Inspect") {} }
                ToolbarItem { Button("Share") {} }.visibilityPriority(.high)
            }, backend: backend)
        })
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: true)
        let controller = WindowToolbarController(window: window, host: host)
        controller.update(host.graph.windowToolbar)
        let toolbar = try #require(window.toolbar)
        let ranks = Dictionary(uniqueKeysWithValues: toolbar.items.compactMap { item in
            item.itemIdentifier.rawValue.hasPrefix("SwiftUI.item.") ? (item.label, item.visibilityPriority.rawValue) : nil
        })
        let low = try #require(ranks["Archive"])
        let aboveLow = try #require(ranks["Rename"])
        let standard = try #require(ranks["Inspect"])
        let high = try #require(ranks["Share"])
        #expect(low < aboveLow && aboveLow < standard && standard < high)
        #expect(standard == NSToolbarItem.VisibilityPriority.standard.rawValue)
    }
}
#endif
