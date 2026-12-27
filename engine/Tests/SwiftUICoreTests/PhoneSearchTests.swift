import Foundation
import Observation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor @Observable
private final class SearchModel {
    var query = ""
    var presented = false
    var submitted: [String] = []
}

@MainActor @Suite(.serialized)
struct PhoneSearchTests {
    private struct Screen: View {
        @Bindable var model: SearchModel
        var placement: SearchFieldPlacement = .automatic

        var body: some View {
            let results = ["Apple", "Pear"].filter { model.query.isEmpty || $0.contains(model.query) }
            NavigationStack {
                List {
                    ForEach(results, id: \.self) { Text($0) }
                }
                .navigationTitle("Fruit")
                .searchable(text: $model.query, isPresented: $model.presented, placement: placement, prompt: "Find fruit")
                .onSubmit(of: .search) { model.submitted.append(model.query) }
                .onSubmit { model.submitted.append("wrong trigger") }
            }
        }
    }

    private func field(_ host: TestHost) throws -> HeadlessView {
        try #require(host.allViews.first { if case .textField = $0.content { return true }; return false })
    }

    private func idle(_ host: TestHost) {
        // TestHost latches even a wake consumed within the same graph update.
        #expect(!host.graph.needsUpdate)
        if host.needsFlush { host.flush() }
        #expect(!host.needsFlush)
        #expect(!host.graph.needsUpdate)
        #expect(!host.graph.hasActiveAnimations)
    }

    @Test(arguments: [false, true], [false, true])
    func bottomSearchLeavesTheScrollingPageVisible(grouped: Bool, sheet: Bool) throws {
        for scheme in [ColorScheme.light, .dark] {
            let content = grouped
                ? AnyView(List { ForEach(0..<50) { Text("Row \($0)") } }.listStyle(.insetGrouped))
                : AnyView(ScrollView { Color.red.frame(height: 2400) })
            let page = NavigationStack { content.searchable(text: .constant("")) }
            let root = sheet ? AnyView(Text("Root").sheet(isPresented: .constant(true)) { page }) : AnyView(page)
            let host = TestHost(root.environment(\.colorScheme, scheme), size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
            let safe = EdgeInsets(top: 62, bottom: 34)
            host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
            host.finishAnimations()
            host.scroll(to: CGPoint(x: 0, y: 320))
            let input = try field(host)
            for keyboard: CGFloat in [0, 328, 0] {
                input.node?.actions.focusChanged?(keyboard > 0)
                host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets(bottom: keyboard))
                host.flush()
                host.finishAnimations()
                let scroll = try #require(host.allViews.first { if case .scrollView = $0.content { return true }; return false })
                #expect(scroll.absoluteFrame.contains(input.absoluteFrame))
                #expect(input.absoluteFrame.maxY <= 874 - keyboard)
                #expect(!hasStrip(host, at: input.absoluteFrame.midY))
                #expect(!host.graph.needsUpdate)
            }
        }
    }

    @Test func bottomToolbarLeavesTheScrollingPageVisible() throws {
        let host = TestHost(NavigationStack {
            ScrollView { Color.red.frame(height: 2400) }
                .toolbar { ToolbarItem(placement: .bottomBar) { Button("Actions") {} } }
        }, size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        let control = try #require(host.view(withText: "Actions"))
        #expect(!hasStrip(host, at: control.absoluteFrame.midY))
    }

    // The page begins above the control. A strip starts near its top and
    // may extend all the way behind the keyboard.
    private func hasStrip(_ host: TestHost, at y: CGFloat) -> Bool {
        host.allViews.contains { view in
            let box = view.absoluteFrame
            guard box.width == 402, box.minY >= y - 64, box.minY <= y, box.maxY > y else { return false }
            switch view.content {
            case .shape(let shape): return shape.fill != nil
            case .color(let color): return color.opacity > 0
            default: return false
            }
        }
    }

    @Test func bottomSearchKeepsItsOuterMarginAcrossHomeInsets() throws {
        let host = TestHost(Screen(model: SearchModel()), size: CGSize(width: 393, height: 700), interfaceFamily: .phone)
        for inset: CGFloat in [0, 34, 0] {
            host.graph.setSafeAreaInsets(container: EdgeInsets(top: 62, bottom: inset), keyboard: EdgeInsets())
            host.flush()
            let input = try field(host)
            #expect(input.absoluteFrame.midY == 648)
            let icon = try #require(host.allViews.first { view in
                if case .image(let image) = view.content { return image.source == .system("magnifyingglass") }
                return false
            }).absoluteFrame
            #expect(abs(icon.minX * 3 - 126) < 0.001 && abs(icon.minY * 3 - 1918) < 0.001)
            #expect(abs(icon.width * 3 - 49) < 0.001 && abs(icon.height * 3 - 50) < 0.001)
            let face = try #require(host.allViews.first { view in
                guard case .shape(let shape) = view.content, shape.fill != nil else { return false }
                return view.absoluteFrame.height == 48 && view.absoluteFrame.contains(input.absoluteFrame)
            })
            #expect(face.absoluteFrame == CGRect(x: 28, y: 624, width: 337, height: 48))
            idle(host)
        }
    }

    @Test func filtersWhileEditingAndFollowsKeyboard() throws {
        let model = SearchModel()
        let host = TestHost(Screen(model: model), size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        let safe = EdgeInsets(top: 62, leading: 0, bottom: 20, trailing: 0)
        host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
        host.flush()
        let input = try field(host)
        #expect(input.absoluteFrame.midY > 790 && input.absoluteFrame.maxY <= 854)
        #expect(input.accessibility?.label == "Find fruit")
        #expect(input.accessibility?.traits.contains(.isSearchField) == true)
        #expect(host.graph.windowToolbar.items.isEmpty)
        idle(host)
        input.node?.actions.focusChanged?(true)
        host.flush()
        #expect(model.presented)
        idle(host)
        host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets(top: 0, leading: 0, bottom: 328, trailing: 0))
        host.flush()
        #expect(input.absoluteFrame.maxY <= 546)
        idle(host)
        host.type("Pe")
        #expect(model.query == "Pe")
        #expect(host.texts.contains("Pear") && !host.texts.contains("Apple"))
        #expect(try field(host) === input)
        idle(host)
        input.node?.actions.submit?()
        host.flush()
        #expect(model.submitted == ["Pe"])
        #expect(model.presented)
        idle(host)
        let clear = try #require(host.allViews.first { $0.accessibility?.label == "Clear" })
        clear.node?.actions.primary?()
        host.flush()
        #expect(model.query.isEmpty && model.presented)
        #expect(host.texts.contains("Apple"))
        idle(host)
        host.type("A")
        let cancel = try #require(host.allViews.first { $0.accessibility?.label == "Cancel" })
        cancel.node?.actions.primary?()
        host.flush()
        #expect(!model.presented && model.query.isEmpty)
        idle(host)
    }

    @Test func explicitDrawerPresentationAndDisabledEditor() throws {
        let model = SearchModel()
        model.presented = true
        let host = TestHost(Screen(model: model, placement: .navigationBarDrawer(displayMode: .always))
            .environment(\.layoutDirection, .rightToLeft)
            .environment(\.colorScheme, .dark)
            .dynamicTypeSize(.accessibility1), size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        let input = try field(host)
        #expect(input.absoluteFrame.midY < 300)
        guard case .textField(let field) = input.content else { return }
        #expect(field.wantsFocus && field.font.size > 17)
        #expect(field.placeholder == "Find fruit")
        let cancel = try #require(host.allViews.first { $0.accessibility?.label == "Cancel" })
        #expect(cancel.absoluteFrame.midX < input.absoluteFrame.midX)
        model.presented = false
        host.flush()
        guard case .textField(let after) = input.content else { return }
        #expect(!after.wantsFocus)
        idle(host)
        let disabled = TestHost(Screen(model: model).disabled(true), interfaceFamily: .phone)
        let other = try self.field(disabled)
        if case .textField(let value) = other.content { #expect(!value.isEnabled) }
        other.node?.actions.focusChanged?(true)
        disabled.flush()
        #expect(!model.presented)
        idle(disabled)
    }

    @Test func suggestionCompletesAndScopeFollowsActivation() throws {
        struct Page: View {
            @State var query = ""
            @State var scope = 0
            var body: some View {
                Text("Found \(query)").searchable(text: $query)
                    .searchScopes($scope) { Text("All").tag(0); Text("Mine").tag(1) }
                    .searchSuggestions { Text("Pears").searchCompletion("pear") }
            }
        }
        let host = TestHost(Page(), interfaceFamily: .phone)
        let input = try field(host)
        input.node?.actions.focusChanged?(true)
        host.flush()
        try #require(host.texts.contains("Pears"))
        #expect(host.texts.contains("Mine"))
        host.tap("Pears")
        #expect(host.texts.contains("Found pear"))
        #expect(!host.texts.contains("Pears"))
        idle(host)
    }
}
