import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneSplitColumnsTests {
    @Test func aColumnAcceptsAnInlineTitleWithoutANestedStack() throws {
        let screen = NavigationSplitView {
            Text("Folders").navigationTitle("Library")
        } detail: {
            VStack { Text("Contents"); Spacer() }
                .navigationTitle("Preview")
                .navigationBarTitleDisplayMode(.inline)
        }
        let host = TestHost(screen, size: CGSize(width: 1280, height: 830), interfaceFamily: .phone)
        host.flush()
        let title = try #require(host.view(withText: "Preview"))
        let first = try #require(host.view(withText: "Contents"))
        // Landscape reserves 24 points above the 44-point bar and 10 below it.
        #expect(title.absoluteFrame.midY == 46)
        #expect(first.absoluteFrame.minY == 78)
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func standaloneTitleModeStillRequiresAPhoneBar() {
        let content = Text("Standalone").navigationBarTitleDisplayMode(.inline)
        let phone = TestHost(content, interfaceFamily: .phone)
        let desktop = TestHost(content, interfaceFamily: .desktop)
        #expect(phone.backend.unsupported.contains("navigationBarTitleDisplayMode"))
        #expect(desktop.backend.unsupported.contains("navigationBarTitleDisplayMode"))
    }

    @Test func eachRegularWidthColumnOwnsItsBarsAndActions() throws {
        var taps: [String] = []
        let screen = NavigationSplitView {
            Text("One")
                .navigationTitle("Folders")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Edit") { taps.append("edit") } }
                    ToolbarItem(placement: .bottomBar) { Button("Create") { taps.append("create") } }
                }
                .navigationSplitViewColumnWidth(280)
        } content: {
            Text("Two")
                .navigationTitle("Photos")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Add") { taps.append("add") } }
                }
        } detail: {
            NavigationStack {
                Text("Three").navigationTitle("Preview").navigationBarTitleDisplayMode(.inline)
            }
        }
        let host = TestHost(screen, size: CGSize(width: 1280, height: 830), interfaceFamily: .phone)
        host.flush()
        #expect(host.graph.navigationTitle == nil)
        #expect(host.graph.windowToolbar.items.isEmpty)
        for title in ["Folders", "Photos", "Preview", "Edit", "Create", "Add"] {
            try #require(host.texts.contains(title))
        }
        let sidebar = try #require(host.view(withText: "One"))
        let center = try #require(host.view(withText: "Two"))
        let add = try #require(host.view(withText: "Add"))
        let detail = try #require(host.view(withText: "Three"))
        #expect(abs(sidebar.absoluteFrame.midX - 140) < 1)
        #expect(center.absoluteFrame.midX > 500)
        #expect(add.absoluteFrame.minX > 280 && add.absoluteFrame.maxX < detail.absoluteFrame.minX)
        host.tap("Edit")
        host.tap("Create")
        host.tap("Add")
        #expect(taps == ["edit", "create", "add"])
    }

    @Test func aTwoColumnWindowCanHideItsSidebar() {
        let screen = NavigationSplitView(columnVisibility: .constant(.detailOnly)) {
            Text("Left").navigationTitle("Hidden")
        } detail: {
            Text("Right").navigationTitle("Shown")
        }
        let host = TestHost(screen, size: CGSize(width: 880, height: 640), interfaceFamily: .phone)
        #expect(host.texts.contains("Shown"))
        #expect(!host.texts.contains("Left") && !host.texts.contains("Hidden"))
    }
}
