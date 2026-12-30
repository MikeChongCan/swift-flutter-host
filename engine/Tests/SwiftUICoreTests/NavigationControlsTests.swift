import Foundation
import Observation
import Testing
import SwiftUIHeadless
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct NavigationControlsTests {
    @Observable final class Model {
        var tab = 0
        var query = "A🐦B"
        var searching = false
        var selection: TextSelection?
        var customization = TabViewCustomization()
        var actions: [String] = []
    }

    private func press(_ label: String, in host: TestHost) throws {
        let target = try #require(host.allViews.first { $0.accessibility?.label == label && $0.node?.actions.primary != nil })
        target.node?.actions.primary?()
        host.flush()
    }

    private func searchInput(_ host: TestHost) -> HeadlessView? {
        host.allViews.first { if case .textField = $0.content { return true }; return false }
    }

    @Test func minimizedSearchExpandsAndSharesUnicodeSelection() throws {
        struct Screen: View {
            @Bindable var model: Model

            var body: some View {
                NavigationStack {
                    Text("Results")
                        .searchable(text: $model.query, isPresented: $model.searching, prompt: "Filter")
                        .searchToolbarBehavior(.minimize)
                        .searchSelection($model.selection)
                }
            }
        }
        let model = Model()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        #expect(searchInput(host) == nil)
        try press("Filter", in: host)
        let field = try #require(searchInput(host))
        #expect(model.searching)
        field.node?.actions.setSelection?(1..<3)
        let indices = try #require(model.selection?.indices)
        guard case .selection(let range) = indices else { Issue.record("Expected a single selection"); return }
        #expect(model.query[range] == "🐦")
        model.selection = TextSelection(insertionPoint: model.query.endIndex)
        host.flush()
        guard case .textField(let updated) = field.content else { Issue.record("Expected a search field"); return }
        #expect(updated.selection == 4..<4)
        try press("Cancel", in: host)
        #expect(!model.searching && model.query.isEmpty)
        #expect(searchInput(host) == nil)
    }

    @Test func searchPresentationCanKeepBottomToolbarActions() throws {
        struct Screen: View {
            @Bindable var model: Model
            var behavior: SearchPresentationToolbarBehavior

            var body: some View {
                NavigationStack {
                    Text("Results")
                        .toolbar { ToolbarItem(placement: .bottomBar) { Button("Action") {} } }
                        .searchable(text: $model.query, isPresented: $model.searching)
                        .searchPresentationToolbarBehavior(behavior)
                }
            }
        }
        for behavior in [SearchPresentationToolbarBehavior.automatic, .avoidHidingContent] {
            let model = Model()
            let host = TestHost(Screen(model: model, behavior: behavior), interfaceFamily: .phone)
            #expect(host.texts.contains("Action"))
            model.searching = true
            host.flush()
            #expect(host.texts.contains("Action") == (behavior == .avoidHidingContent))
        }
    }

    @Test func toolbarMenusRunActions() throws {
        let model = Model()
        let host = TestHost(NavigationStack {
            Text("Page content")
                .navigationTitle("Page title")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarTitleMenu { Button("Rename") { model.actions.append("rename") } }
                .toolbarOverflowMenu { Button("Duplicate") { model.actions.append("duplicate") } }
        }, interfaceFamily: .phone)
        try press("Page title", in: host)
        try #require(host.texts.contains("Rename"))
        host.tap("Rename")
        host.finishAnimations()
        try press("More", in: host)
        try #require(host.texts.contains("Duplicate"))
        host.tap("Duplicate")
        #expect(model.actions == ["rename", "duplicate"])
    }

    @Test func contextMenuPreviewStaysOpenForDisabledDismissal() throws {
        let model = Model()
        let host = TestHost(Text("Source")
            .contextMenu {
                Button("Increment") { model.actions.append("increment") }
                    .menuActionDismissBehavior(.disabled)
                Button("Done") { model.actions.append("done") }
            } preview: {
                Text("Custom preview").frame(width: 140, height: 90)
            }, interfaceFamily: .phone)
        host.secondaryClick("Source")
        #expect(host.texts.contains("Custom preview"))
        host.tap("Increment")
        #expect(host.texts.contains("Custom preview"))
        host.tap("Increment")
        host.tap("Done")
        host.finishAnimations()
        #expect(!host.texts.contains("Custom preview"))
        #expect(model.actions == ["increment", "increment", "done"])
    }

    @Test func minimizeOnDownwardScrollAndRestoreAtEdge() throws {
        let host = TestHost(NavigationStack {
            ScrollView { Text("Content").frame(height: 1400) }
                .navigationTitle("Title")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarMinimizationBehavior(.onScrollDown, for: .navigationBar)
                .toolbarMinimizationRestoration(.atScrollEdge, for: .navigationBar)
        }, interfaceFamily: .phone)
        func reservedTopInset() throws -> CGFloat {
            try #require(host.allViews.compactMap { view -> CGFloat? in
                if case .scrollView(let scroll) = view.content { return scroll.indicatorInsets.top }
                return nil
            }.first)
        }
        let expanded = try reservedTopInset()
        #expect(expanded > 0)
        host.scroll(to: CGPoint(x: 0, y: 100))
        #expect(try reservedTopInset() == 0)
        host.scroll(to: CGPoint(x: 0, y: 50))
        #expect(try reservedTopInset() == 0)
        host.scroll(to: .zero)
        #expect(try reservedTopInset() == expanded)
        #expect(!host.graph.needsUpdate)
    }

    @Test(arguments: [false, true])
    func zoomUsesTheMatchedSourceAndReversesOnPop(valueDestination: Bool) throws {
        struct Screen: View {
            @Namespace private var namespace
            let valueDestination: Bool

            var body: some View {
                NavigationStack {
                    if valueDestination {
                        NavigationLink(value: 1) { source }
                            .navigationDestination(for: Int.self) { _ in destination }
                    } else {
                        NavigationLink { destination } label: { source }
                    }
                }
            }

            private var source: some View {
                Text("Open card")
                    .frame(width: 105, height: 62)
                    .matchedTransitionSource(id: "card", in: namespace) {
                        $0.background(.blue).clipShape(RoundedRectangle(cornerRadius: 9)).shadow(radius: 4)
                    }
            }

            private var destination: some View {
                Text("Destination").navigationTransition(.zoom(sourceID: "card", in: namespace))
            }
        }
        let host = TestHost(Screen(valueDestination: valueDestination), size: CGSize(width: 400, height: 650), interfaceFamily: .phone)
        host.tap("Open card")
        #expect(host.graph.hasActiveAnimations)
        let zooming = host.allViews.compactMap(\.node).filter { node in
            node.presentation.scale.width >= 0.24 && node.presentation.scale.width <= 0.29 && node.presentation.scale.height < 0.15
        }
        #expect(!zooming.isEmpty)
        #expect(host.backend.unsupported.isEmpty)
        host.finishAnimations()
        #expect(host.texts.contains("Destination"))
        #expect(host.graph.handleBack())
        host.flush()
        host.advance(by: 0.18)
        #expect(host.allViews.compactMap(\.node).contains { $0.presentation.scale.width < 0.95 })
        host.finishAnimations()
        #expect(!host.texts.contains("Destination"))
        #expect(host.texts.contains("Open card"))
    }

    @Test func aPresentedSheetZoomsFromItsSourceWithoutANavigationStack() throws {
        struct Screen: View {
            @Namespace var namespace
            @State var show = false

            var body: some View {
                Button("Open info") { show = true }
                    .frame(width: 90, height: 48)
                    .matchedTransitionSource(id: "information", in: namespace) { $0.clipShape(RoundedRectangle(cornerRadius: 12)) }
                    .sheet(isPresented: $show) {
                        Text("Info sheet")
                            .navigationTransition(.zoom(sourceID: "information", in: namespace))
                    }
            }
        }
        let host = TestHost(Screen(), size: CGSize(width: 400, height: 700), interfaceFamily: .phone)
        host.tap("Open info")
        #expect(host.allViews.compactMap(\.node).contains { $0.presentation.scale.width < 0.40 })
        #expect(host.backend.unsupported.isEmpty)
        host.finishAnimations()
        #expect(host.texts.contains("Info sheet"))
        #expect(host.graph.handleBack())
        host.flush()
        host.advance(by: 1.0 / 60)
        host.advance(by: 0.18)
        #expect(host.allViews.compactMap(\.node).contains { $0.presentation.scale.width < 0.95 })
        host.finishAnimations()
        #expect(!host.texts.contains("Info sheet"))
    }

    @Test func searchTabActivationAndCustomizationAffectDisplayedTabs() throws {
        struct Screen: View {
            @Bindable var model: Model

            var body: some View {
                TabView(selection: $model.tab) {
                    Tab("Home", systemImage: "house", value: 0) { Text("Home page") }
                    Tab("Library", systemImage: "book", value: 1) { Text("Library page") }
                        .customizationID("library")
                    Tab(value: 2, role: .search) { Text("Search page") }
                }
                .tabViewCustomization($model.customization)
                .tabViewSearchActivation(.searchTabSelection)
                .searchable(text: $model.query, isPresented: $model.searching, prompt: "Find a book")
            }
        }
        let model = Model()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        #expect(searchInput(host) == nil)
        model.customization[tab: "library"].tabBarVisibility = .hidden
        host.flush()
        #expect(!host.texts.contains("Library"))
        host.tap("Search")
        #expect(model.tab == 2 && model.searching)
        #expect(searchInput(host) != nil)
        host.tap("Home")
        #expect(model.tab == 0 && !model.searching)
        #expect(searchInput(host) == nil)
        #expect(host.texts.contains("Home page"))
    }

    @Test func switchingTabsKeepsTheVisitedNavigationStack() throws {
        let host = TestHost(TabView {
            Tab("One", systemImage: "1.circle") {
                NavigationStack {
                    NavigationLink("Show detail") { Text("Retained detail") }
                }
            }
            Tab("Two", systemImage: "2.circle") { Text("Second tab") }
        }, interfaceFamily: .phone)
        host.tap("Show detail")
        host.finishAnimations()
        #expect(host.graph.canGoBack)
        host.tap("Two")
        #expect(!host.texts.contains("Retained detail"))
        #expect(!host.graph.canGoBack)
        host.tap("One")
        #expect(host.texts.contains("Retained detail"))
        #expect(host.graph.canGoBack)
    }

    @Test func minimizationMovesTheAccessoryInlineAcrossNavigationAndScroll() throws {
        struct Accessory: View {
            @Environment(\.tabViewBottomAccessoryPlacement) private var placement
            var body: some View { Text(placement == .inline ? "Inline accessory" : "Expanded accessory") }
        }
        let host = TestHost(TabView {
            Tab("Home", systemImage: "house") {
                NavigationStack { ScrollView { Text("Page").frame(height: 1400) } }
            }
            Tab("Other", systemImage: "book") { Text("Other content") }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory { Accessory() }, interfaceFamily: .phone)

        #expect(host.texts.contains("Expanded accessory"))
        host.scroll(to: CGPoint(x: 0, y: 100))
        #expect(host.texts.contains("Inline accessory"))
        try press("Show all tabs", in: host)
        #expect(host.texts.contains("Expanded accessory"))
    }

    @Test func pageTabsCanBeSwipedAndSelectedUsingTheirIndex() throws {
        struct Screen: View {
            @Bindable var model: Model
            var body: some View {
                TabView(selection: $model.tab) {
                    Text("First page").tag(0)
                    Text("Second page").tag(1)
                }
                .tabViewStyle(.page(indexDisplayMode: .always))
                .indexViewStyle(.page(backgroundDisplayMode: .always))
            }
        }
        let model = Model()
        let host = TestHost(Screen(model: model), size: CGSize(width: 400, height: 600), interfaceFamily: .phone)
        try press("Page 2 of 2", in: host)
        #expect(model.tab == 1)
        host.scroll(to: CGPoint(x: 400, y: 0))
        host.scroll(to: .zero)
        #expect(model.tab == 0)
    }

    @Test func sidebarContentToolbarKeepsItsActionWhenTabsChange() {
        let model = Model()
        let host = TestHost(TabView {
            Tab("First", systemImage: "1.circle") { Text("First content") }
            Tab("Second", systemImage: "2.circle") { Text("Second content") }
        }
        .tabViewStyle(.sidebarAdaptable)
        .defaultTabBarPlacement(.sidebar)
        .contentToolbar(for: .tabViewSidebar) {
            ToolbarItem(placement: .primaryAction) { Button("Shared action") { model.actions.append("shared") } }
        }, interfaceFamily: .phone)
        host.tap("Shared action")
        host.tap("Second")
        host.tap("Shared action")
        #expect(host.texts.contains("Second content"))
        #expect(model.actions == ["shared", "shared"])
    }

    @Test func paletteAppliesTheRequestedVariantOnlyToTheSelectedSymbol() {
        struct Screen: View {
            @Bindable var model: Model
            var body: some View {
                Picker("Indicator", selection: $model.tab) {
                    Image(systemName: "bell").tag(0)
                    Image(systemName: "bookmark").tag(1)
                }
                .pickerStyle(.palette)
                .paletteSelectionEffect(.symbolVariant(.fill))
            }
        }
        let model = Model()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        func sources() -> Set<String> {
            Set(host.allViews.compactMap { view in
                if case .image(let image) = view.content, case .system(let name) = image.source { return name }
                return nil
            })
        }
        #expect(sources() == ["bell.fill", "bookmark"])
        model.tab = 1
        host.flush()
        #expect(sources() == ["bell", "bookmark.fill"])
    }

    @Test func searchReportsAnUnavailableInlineDictationRequest() {
        let inline = TestHost(Text("Results").searchable(text: .constant(""))
            .searchDictationBehavior(.inline(activation: .onSelect)), interfaceFamily: .phone)
        #expect(inline.backend.unsupported.contains("searchDictationBehavior inline speech input"))
        let prevented = TestHost(Text("Results").searchable(text: .constant(""))
            .searchDictationBehavior(.preventDictation), interfaceFamily: .phone)
        #expect(prevented.backend.unsupported.isEmpty)
    }
}
