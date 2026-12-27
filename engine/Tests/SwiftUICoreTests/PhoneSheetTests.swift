import Foundation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
@Suite(.serialized)
struct PhoneSheetTests {
    private let safe = EdgeInsets(top: 62, bottom: 34)

    private func phone<V: View>(_ view: V) -> TestHost {
        TestHost(size: CGSize(width: 402, height: 874), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: view, backend: backend)
            graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
            return graph
        }
    }

    @Test func nestedStackOwnsOneBarAboveTheFormAndKeyboard() throws {
        struct Screen: View {
            @State private var open = false
            var body: some View {
                Button("Open") { open = true }
                    .sheet(isPresented: $open) {
                        NavigationStack {
                            ScrollView { Text("First").frame(height: 1200, alignment: .top) }
                                .navigationTitle("Editor")
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { open = false } }
                                    ToolbarItem(placement: .confirmationAction) { Button("Save") { open = false } }
                                }
                        }
                    }
            }
        }
        let host = phone(Screen())
        host.tap("Open")
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { view in
            if case .effect(.clip) = view.content { return view.absoluteFrame.minY == 62 }
            return false
        })
        #expect(sheet.absoluteFrame == CGRect(x: 0, y: 62, width: 402, height: 812))
        let corners = UnevenRoundedRectangle(topLeadingRadius: 44, topTrailingRadius: 44)
        #expect(sheet.content == .effect(.clip(corners.path(in: CGRect(origin: .zero, size: sheet.frame.size)))))
        let modal = try #require(host.allViews.first { $0.accessibility?.traits.contains(.isModal) == true })
        #expect(modal.absoluteFrame == CGRect(x: 0, y: 0, width: 402, height: 874))
        #expect(modal.allDescendants.contains { $0.text == "Editor" })
        #expect(host.views(withText: "Editor").count == 1)
        #expect(host.views(withText: "Save").count == 1)
        #expect(host.views(withText: "Cancel").count == 1)
        #expect(host.view(withText: "Editor")?.absoluteFrame.minY == 136)
        #expect(host.view(withText: "First")?.absoluteFrame.minY == 184)
        #expect(host.view(withText: "Save")?.absoluteFrame.midY == 100)
        #expect(host.view(withText: "Cancel")?.absoluteFrame.midY == 100)
        #expect(host.graph.windowToolbar.items.isEmpty)
        for label in ["Cancel", "Save"] {
            let text = try #require(host.view(withText: label)).absoluteFrame
            let face = try #require(host.allViews.first { view in
                guard case .shape(let shape) = view.content, shape.fill != nil else { return false }
                return view.absoluteFrame.height == 44 && view.absoluteFrame.contains(text)
            })
            #expect(face.absoluteFrame.minX == text.minX - 16)
            #expect(face.absoluteFrame.maxX == text.maxX + 16)
        }
        let scroll = try #require(host.allViews.first { if case .scrollView = $0.content { return true }; return false })
        host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets(bottom: 328))
        host.flush()
        host.finishAnimations()
        guard case .scrollView(let content) = scroll.content else { Issue.record("Expected scroll content"); return }
        #expect(scroll.absoluteFrame.maxY - content.indicatorInsets.bottom == 546)
        #expect(host.view(withText: "First")?.absoluteFrame.minY == 184)
        #expect(host.view(withText: "Save")?.absoluteFrame.midY == 100)
        host.tap("Cancel")
        host.finishAnimations()
        #expect(!host.graph.canGoBack)
        #expect(host.view(withText: "Editor") == nil)
    }

    @Test func bareSheetUsesLiveToolbarAndDismissEnvironment() throws {
        struct Actions: View {
            @Environment(\.dismiss) private var dismiss
            @State private var ready = false

            var body: some View {
                Button("Prepare") { ready = true }
                    .navigationTitle("Inline")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(ready ? "Finish" : "Wait") { dismiss() }.disabled(!ready)
                        }
                    }
                    .presentationCornerRadius(12)
            }
        }
        struct Screen: View {
            @State private var open = false
            var body: some View {
                Button("Start") { open = true }.sheet(isPresented: $open) { Actions() }
            }
        }
        let host = phone(Screen())
        host.tap("Start")
        host.finishAnimations()
        #expect(host.view(withText: "Inline")?.absoluteFrame.midX == 201)
        #expect(host.view(withText: "Wait")?.absoluteFrame.midY == 100)
        #expect(host.allViews.contains { $0.content == .effect(.opacity(0.4)) })
        host.tap("Wait")
        #expect(host.graph.canGoBack)
        host.tap("Prepare")
        #expect(host.view(withText: "Wait") == nil)
        #expect(host.views(withText: "Finish").count == 1)
        #expect(!host.allViews.contains { $0.content == .effect(.opacity(0.4)) })
        let sheet = try #require(host.allViews.first { if case .effect(.clip) = $0.content { return true }; return false })
        let corners = UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12)
        #expect(sheet.content == .effect(.clip(corners.path(in: CGRect(origin: .zero, size: sheet.frame.size)))))
        host.tap("Finish")
        host.finishAnimations()
        #expect(!host.graph.canGoBack)
    }

    @Test func toolbarFollowsAppearanceWithoutRebuildingItems() throws {
        let host = phone(NavigationStack {
            Text("Page")
                .navigationTitle("Home")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Add", systemImage: "plus") {} }
                }
        })
        for scheme in [ColorScheme.light, .dark, .light] {
            host.graph.setEnvironment { $0.colorScheme = scheme }
            host.flush()
            host.finishAnimations()
            let symbol = try #require(host.allViews.first { if case .image = $0.content { return true }; return false })
            let capsule = try #require(host.allViews.first { view in
                guard case .shape(let shape) = view.content, shape.fill != nil else { return false }
                return view.frame.size == CGSize(width: 44, height: 44)
            })
            guard case .image(let image) = symbol.content, case .shape(let face) = capsule.content else {
                Issue.record("Expected symbol and capsule")
                return
            }
            let expected = scheme == .dark ? Color.rgb(31 / 255, 31 / 255, 31 / 255) : Color.rgb(244 / 255, 244 / 255, 248 / 255)
            #expect(face.fill == expected)
            #expect(image.pointSize == 22 && image.weight == .regular)
            #expect(image.tint == Color.primary.resolve(in: host.graph._environment))
        }
    }
}
