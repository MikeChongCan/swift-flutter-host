import Foundation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
@Suite(.serialized)
struct PhoneSheetTests {
    private let safe = EdgeInsets(top: 62, bottom: 34)

    private struct Quarter: CustomPresentationDetent {
        static func height(in context: Context) -> CGFloat? {
            context.colorScheme == .dark ? nil : context.maxDetentValue / 4
        }
    }

    private struct Detents: View {
        @State var open = true
        @State var selected = PresentationDetent.height(180)
        @State var locked = false

        var body: some View {
            Button("Open") { open = true }
                .sheet(isPresented: $open) {
                    VStack {
                        Button("Quarter") { selected = .custom(Quarter.self) }
                        Button("Half") { selected = .fraction(0.5) }
                        Button("Lock") { locked.toggle() }
                        Text(selected == .large ? "Full" : "Partial")
                    }
                    .presentationDetents([.custom(Quarter.self), .height(180), .fraction(0.5), .large], selection: $selected)
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.5)))
                    .interactiveDismissDisabled(locked)
                }
        }
    }

    @Test func sheetSelectionDragAndModalOrder() throws {
        let host = phone(Detents())
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let drag = try #require(sheet.node?.actions.sheetDrag)
        #expect(sheet.absoluteFrame.height == 180 + safe.bottom - 8)
        #expect(!host.allViews.contains { $0.accessibility?.traits.contains(.isModal) == true })
        host.tap("Quarter")
        host.finishAnimations()
        #expect(sheet.absoluteFrame.height == (874 - safe.top - safe.bottom) / 4 + safe.bottom - 8)
        host.tap("Half")
        host.finishAnimations()
        #expect(sheet.absoluteFrame.height == (874 - safe.top - safe.bottom) / 2 + safe.bottom - 8)
        drag.handle(.began, translation: 0, velocity: 0)
        drag.handle(.moved, translation: -60, velocity: 0)
        host.flush()
        #expect(sheet.absoluteFrame.height == (874 - safe.top - safe.bottom) / 2 + safe.bottom - 8 + 60)
        drag.handle(.ended, translation: -300, velocity: 0)
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Full"))
        #expect(sheet.absoluteFrame.minY == safe.top)
        #expect(host.allViews.contains { $0.accessibility?.traits.contains(.isModal) == true })
        host.tap("Lock")
        drag.handle(.began, translation: 0, velocity: 0)
        drag.handle(.ended, translation: 850, velocity: 0)
        host.flush()
        host.finishAnimations()
        #expect(host.graph.canGoBack)
        #expect(host.texts.contains("Partial"))
        #expect(host.graph.handleBack())
        host.flush()
        #expect(host.graph.canGoBack)
        host.tap("Lock")
        #expect(host.graph.handleBack())
        host.flush()
        #expect(!host.graph.canGoBack)
    }

    @Test func keyboardExpandsMediumAndKeepsTheCustomBackground() throws {
        struct Screen: View {
            @State var open = true
            @State var detent = PresentationDetent.medium
            var body: some View {
                Text("Root").sheet(isPresented: $open) {
                    NavigationStack { Text(detent == .large ? "Large" : "Medium") }
                        .presentationDetents([.medium, .large], selection: $detent)
                        .presentationBackground { Color.red }
                        .presentationDragIndicator(.hidden)
                }
            }
        }
        let host = phone(Screen())
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        #expect(sheet.absoluteFrame.height == (874 - safe.bottom) / 2 + safe.bottom - 8)
        let background = try #require(sheet.allDescendants.first { $0.content == .color(Color.red.resolve(in: EnvironmentValues())) })
        #expect(background.absoluteFrame == sheet.absoluteFrame)
        #expect(!sheet.allDescendants.contains { $0.frame.size == CGSize(width: 60, height: 4) })
        host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets(bottom: 328))
        host.flush()
        host.finishAnimations()
        #expect(sheet.absoluteFrame.minY == safe.top)
        #expect(host.texts.contains("Large"))
        #expect(host.view(withText: "Large")?.absoluteFrame.maxY ?? 874 <= 546)
    }

    @Test func spokenAdjustmentsChangeAnUnboundSheet() throws {
        struct Screen: View {
            @State var open = true
            var body: some View {
                Text("Root").sheet(isPresented: $open) {
                    Text("Sheet").presentationDetents([.large, .medium])
                }
            }
        }
        let host = phone(Screen())
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let modal = try #require(host.allViews.first { $0.accessibility?.traits.contains(.isModal) == true })
        let adjust = try #require(modal.accessibility?.actions.first { $0.kind == .adjust(.increment) })
        #expect(modal.accessibility?.label == "Sheet")
        #expect(modal.accessibility?.value == "1 of 2")
        #expect(sheet.absoluteFrame.minY > safe.top)
        #expect(sheet.allDescendants.contains { $0.frame.size == CGSize(width: 60, height: 4) })
        adjust.perform()
        host.flush()
        host.finishAnimations()
        #expect(sheet.absoluteFrame.minY == safe.top)
        #expect(modal.accessibility?.value == "2 of 2")
        let lower = try #require(modal.accessibility?.actions.first { $0.kind == .adjust(.decrement) })
        lower.perform()
        host.flush()
        host.finishAnimations()
        #expect(sheet.absoluteFrame.minY > safe.top)
        #expect(host.graph.canGoBack)
    }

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
