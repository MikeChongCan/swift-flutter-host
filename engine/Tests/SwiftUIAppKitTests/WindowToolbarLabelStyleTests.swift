#if canImport(AppKit)
import AppKit
import SwiftUI
import Testing
@testable import SwiftUIAppKit

@MainActor
struct WindowToolbarLabelStyleTests {
    private struct ToolbarPage: View {
        let split: Bool

        var body: some View {
            if split {
                NavigationSplitView { Text("Folders") } detail: { detail }
            } else {
                detail
            }
        }

        private var detail: some View {
            Text("Content").toolbar { Button("Share", systemImage: "square.and.arrow.up") {} }
        }
    }

    @Test(arguments: [false, true])
    func nativeToolbarAppliesFixedStyleAndReportsDisplayModeChangesThroughItsBinding(split: Bool) throws {
        var selected = ToolbarLabelStyle.titleAndIcon
        let binding = Binding(get: { selected }, set: { selected = $0 })
        var descriptions: [WindowDescription] = []
        WindowGroup { ToolbarPage(split: split) }.windowToolbarLabelStyle(fixed: .titleOnly)._collectWindows(into: &descriptions)
        WindowGroup { ToolbarPage(split: split) }.windowToolbarLabelStyle(binding)._collectWindows(into: &descriptions)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 700, height: 300),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.title = "Library"

        let fixed = try #require(descriptions.first)
        let fixedHost = GraphHostingView(makeGraph: fixed.makeGraph)
        let controller = WindowToolbarController(window: window, host: fixedHost)
        controller.update(fixedHost.graph.windowToolbar)
        let toolbar = try #require(window.toolbar)
        #expect(fixedHost.graph.windowToolbar.labelStyle == .titleOnly)
        #expect(fixedHost.graph.windowToolbar.chrome.hasSidebar == split)
        #expect(toolbar.displayMode == .labelOnly)
        #expect(!toolbar.allowsUserCustomization)
        if #available(macOS 15, *) { #expect(!toolbar.allowsDisplayModeCustomization) }

        let adjustable = try #require(descriptions.last)
        let adjustableHost = GraphHostingView(makeGraph: adjustable.makeGraph)
        controller.update(adjustableHost.graph.windowToolbar)
        #expect(toolbar.displayMode == .iconAndLabel)
        if #available(macOS 15, *) {
            #expect(toolbar.allowsDisplayModeCustomization)
            #expect(!toolbar.allowsUserCustomization)
        } else {
            #expect(toolbar.allowsUserCustomization)
        }
        #expect(selected == .titleAndIcon)
        toolbar.displayMode = .iconOnly
        #expect(selected == .iconOnly)
        toolbar.displayMode = .labelOnly
        #expect(selected == .titleOnly)
    }
}
#endif
