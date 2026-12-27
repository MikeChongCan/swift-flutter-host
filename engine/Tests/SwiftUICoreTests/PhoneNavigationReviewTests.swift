import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneNavigationReviewTests {
    @Test func rtlBackPrecedesLeadingItems() throws {
        let host = TestHost(NavigationStack {
            NavigationLink("Push") {
                Text("Page").toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("Filter") {} }
                }
            }
        }.environment(\.layoutDirection, .rightToLeft), interfaceFamily: .phone)
        host.tap("Push")
        host.finishAnimations()
        let back = try #require(host.allViews.first { $0.accessibility?.label == "Back" })
        let filter = try #require(host.view(withText: "Filter"))
        #expect(back.absoluteFrame.minX > filter.absoluteFrame.maxX)
    }

    @Test func bareCoverHonorsInlineMode() throws {
        struct Screen: View {
            @State var open = false
            var body: some View {
                Button("Open") { open = true }
                    .fullScreenCover(isPresented: $open) {
                        Text("Content").navigationTitle("Preview").navigationBarTitleDisplayMode(.inline)
                    }
            }
        }
        let host = TestHost(Screen(), interfaceFamily: .phone)
        host.tap("Open")
        host.finishAnimations()
        let title = try #require(host.view(withText: "Preview"))
        #expect(title.absoluteFrame.midY == 22)
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test(arguments: [false, true])
    func drawerMovesWithLargeTitle(inSheet: Bool) throws {
        let page = ScrollView { Text("Tall").frame(height: 1500) }
                .navigationTitle("Title")
                .searchable(text: .constant(""), placement: .navigationBarDrawer(displayMode: .always))
        let host = inSheet
            ? TestHost(Text("Root").sheet(isPresented: .constant(true)) { page }, interfaceFamily: .phone)
            : TestHost(NavigationStack { page }, interfaceFamily: .phone)
        host.finishAnimations()
        let field = try #require(host.allViews.first { if case .textField = $0.content { return true }; return false })
        let start = field.absoluteFrame.midY
        for offset in [30, 100, 0] {
            host.scroll(to: CGPoint(x: 0, y: offset))
            #expect(field.absoluteFrame.midY == start - CGFloat(min(62, offset)))
            #expect(!host.graph.needsUpdate)
        }
    }

    @Test(arguments: [LayoutDirection.leftToRight, .rightToLeft])
    func siblingInsertionKeepsItemState(direction: LayoutDirection) throws {
        struct CounterItem: View {
            @State var count = 0
            var body: some View { Button("Count \(count)") { count += 1 } }
        }
        struct Screen: View {
            @State var extra = false
            var body: some View {
                NavigationStack {
                    Button("Toggle") { extra.toggle() }
                        .toolbar {
                            if extra { ToolbarItem { Button("Undo") {} } }
                            ToolbarItem { CounterItem() }
                            if extra { ToolbarItem { Button("Redo") {} } }
                        }
                }
            }
        }
        let host = TestHost(Screen().environment(\.layoutDirection, direction), interfaceFamily: .phone)
        host.tap("Count 0")
        try #require(host.texts.contains("Count 1"))
        host.tap("Toggle")
        #expect(host.texts.contains("Count 1"))
        #expect(host.texts.contains("Undo"))
        host.tap("Toggle")
        #expect(host.texts.contains("Count 1"))
    }
}

extension PhoneNavigationReviewTests {
    @Test func editingBelongsToEachPresentedPage() throws {
        struct Page: View {
            let name: String
            @Environment(\.editMode) var mode
            var body: some View {
                VStack {
                    Text(name + (mode?.wrappedValue.isEditing == true ? " active" : " inactive"))
                    EditButton()
                }
            }
        }
        struct Screen: View {
            @State var open = false
            var body: some View {
                NavigationStack {
                    VStack {
                        Page(name: "Root")
                        NavigationLink("Push") { Page(name: "Pushed") }
                        Button("Show") { open = true }
                    }
                    .sheet(isPresented: $open) { Page(name: "Sheet") }
                }
            }
        }
        let host = TestHost(Screen(), interfaceFamily: .phone)
        host.tap("Edit")
        try #require(host.texts.contains("Root active"))
        host.tap("Push")
        host.finishAnimations()
        #expect(host.texts.contains("Pushed inactive"))
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Root active"))
        host.tap("Show")
        host.finishAnimations()
        try #require(host.texts.contains("Sheet inactive"))
        host.tap("Edit")
        #expect(host.texts.contains("Sheet active"))
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        host.tap("Show")
        host.finishAnimations()
        #expect(host.texts.contains("Sheet inactive"))
        #expect(host.texts.contains("Root active"))
    }
}
