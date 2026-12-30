#if canImport(AppKit)
import AppKit
import SwiftUI
import Testing
@testable import SwiftUIAppKit

@MainActor
struct WindowToolbarConfigurationTests {
    @Test func systemItemsKeepTheirActionsAndMoveToRequestedNativePositions() throws {
        let host = GraphHostingView(makeGraph: { backend in
            ViewGraph(rootView: NavigationSplitView {
                Text("Folders")
            } detail: {
                Text("Library content")
                    .searchable(text: .constant(""), prompt: "Filter")
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) { Button("Sort") {} }
                        DefaultToolbarItem(kind: .search, placement: .topBarLeading)
                        ToolbarSpacer(.fixed, placement: .topBarLeading)
                        ToolbarItem(placement: .topBarLeading) { Button("New") {} }
                        ToolbarItem(placement: .topBarTrailing) { Button("Share") {} }
                        DefaultToolbarItem(kind: .title, placement: .topBarTrailing)
                        DefaultToolbarItem(kind: .sidebarToggle, placement: .topBarTrailing)
                    }
            }, backend: backend)
        })
        let window = makeWindow()
        let controller = WindowToolbarController(window: window, host: host)
        let content = host.graph.windowToolbar
        controller.update(content)
        let toolbar = try #require(window.toolbar)
        let searchEntry = try #require(content.items.first { $0.search != nil })
        let searchID = NSToolbarItem.Identifier("SwiftUI.item.\(searchEntry.id)")
        let ids = toolbar.items.map(\.itemIdentifier)
        let sort = try #require(toolbar.items.firstIndex { $0.label == "Sort" })
        let search = try #require(ids.firstIndex(of: searchID))
        let spacer = try #require(ids.firstIndex(of: .space))
        let create = try #require(toolbar.items.firstIndex { $0.label == "New" })
        let share = try #require(toolbar.items.firstIndex { $0.label == "Share" })
        let title = try #require(ids.firstIndex(of: WindowToolbarController.title))
        let sidebar = try #require(ids.firstIndex(of: WindowToolbarController.toggleSidebar))
        #expect(sort < search && search < spacer && spacer < create)
        #expect(share < title && title < sidebar)
        #expect(ids.filter { $0 == searchID }.count == 1)
        #expect(toolbar.items[search].view != nil)
        #expect(toolbar.items[sidebar].action != nil)
    }

    @Test func customizationUsesNativePaletteDefaultsAndKeepsRequiredItems() async throws {
        let toolbarID = "Toolbar test \(UUID().uuidString)"
        let host = GraphHostingView(makeGraph: { backend in
            ViewGraph(rootView: Text("Library content").toolbar(id: toolbarID) {
                ToolbarItem(id: "sort") { Button("Sort") {} }.customizationBehavior(.disabled)
                ToolbarItem(id: "archive") { Button("Archive") {} }.defaultCustomization(.hidden)
                ToolbarItem(id: "share") { Button("Share") {} }.customizationBehavior(.reorderable)
                ToolbarItem(id: "inspect") { Button("Inspect") {} }
            }, backend: backend)
        })
        let window = makeWindow()
        let controller = WindowToolbarController(window: window, host: host)
        let content = host.graph.windowToolbar
        controller.update(content)
        let toolbar = try #require(window.toolbar)
        #expect(toolbar.allowsUserCustomization && toolbar.autosavesConfiguration)
        let allowed = controller.toolbarAllowedItemIdentifiers(toolbar)
        let defaults = controller.toolbarDefaultItemIdentifiers(toolbar)
        let archive = try #require(allowed.first { $0.rawValue.hasSuffix("archive") })
        let sort = try #require(defaults.first { $0.rawValue.hasSuffix("sort") })
        let share = try #require(defaults.first { $0.rawValue.hasSuffix("share") })
        let inspect = try #require(defaults.first { $0.rawValue.hasSuffix("inspect") })
        let fixed = controller.toolbarImmovableItemIdentifiers(toolbar)
        #expect(fixed.contains(sort) && !fixed.contains(share) && !defaults.contains(archive))
        #expect(!toolbar.items.map(\.itemIdentifier).contains(archive))

        let index = try #require(toolbar.items.firstIndex { $0.itemIdentifier == share })
        toolbar.removeItem(at: index)
        await withCheckedContinuation { (turn: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async { turn.resume() }
        }
        let afterRemovingRequired = toolbar.items.map(\.itemIdentifier)
        #expect(afterRemovingRequired.contains(share))

        let inspectIndex = try #require(toolbar.items.firstIndex { $0.itemIdentifier == inspect })
        toolbar.removeItem(at: inspectIndex)
        toolbar.insertItem(withItemIdentifier: archive, at: toolbar.items.count)
        controller.update(content)
        let visible = toolbar.items.map(\.itemIdentifier)
        #expect(visible.contains(archive) && visible.contains(share) && !visible.contains(inspect))
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 420),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.title = "Library"
        return window
    }
}
#endif
