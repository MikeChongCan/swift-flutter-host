import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct NavigationMenuTests {
    @MainActor @Observable
    fileprivate final class Model {
        var path: [Int] = []
        var column = NavigationSplitViewColumn.sidebar
        var presented = false
        var count = 0
    }

    private func stack(_ model: Model, @ViewBuilder _ root: () -> some View) -> TestHost {
        let path = Binding(get: { model.path }, set: { model.path = $0 })
        return TestHost(NavigationStack(path: path) {
            root().navigationDestination(for: Int.self) { value in
                VStack { Text("Page \(value)"); Menu("Details") { Button("Reply") {} } }
            }
        }, size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
    }

    @Test(arguments: [false, true])
    func aPushClosesTheMenuAndItsSubmenu(context: Bool) throws {
        let model = Model()
        let host = stack(model) {
            if context {
                Text("Tools").contextMenu {
                    Menu("Colors") { Button("Blue") {} }
                }
            } else {
                Menu("Tools") {
                    Menu("Colors") { Button("Blue") {} }
                }
            }
        }
        if context { host.secondaryClick("Tools") } else { host.tap("Tools") }
        host.finishAnimations()
        try #require(host.texts.contains("Colors"))
        host.tap("Colors")
        host.finishAnimations()
        try #require(host.texts.contains("Blue"))
        model.path = [1]
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Page 1"))
        #expect(!host.texts.contains("Colors") && !host.texts.contains("Blue"))
        #expect(host.graph.presentations.entries.value.isEmpty)
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(model.path.isEmpty && !host.graph.canGoBack)
        #expect(!host.texts.contains("Colors"))
    }

    @Test func keepingAMenuOpenForAnActionDoesNotKeepItOverAnotherPage() throws {
        let model = Model()
        let host = stack(model) {
            Menu("Tools") {
                Button("Count") { model.count += 1 }.menuActionDismissBehavior(.disabled)
                Button("Go") { model.path = [1] }.menuActionDismissBehavior(.disabled)
            }
        }
        host.tap("Tools")
        host.finishAnimations()
        try #require(host.texts.contains("Count"))
        host.tap("Count")
        host.finishAnimations()
        #expect(model.count == 1 && host.texts.contains("Go"))
        host.tap("Go")
        host.finishAnimations()
        #expect(host.texts.contains("Page 1") && !host.texts.contains("Go"))
        #expect(host.graph.presentations.entries.value.isEmpty)
    }

    @Test func toolbarMenusAlsoBelongToTheirPage() throws {
        let model = Model()
        let host = stack(model) {
            Text("Home").toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Tools") { Button("Inspect") {} }
                }
            }
        }
        host.tap("Tools")
        host.finishAnimations()
        try #require(host.texts.contains("Inspect"))
        model.path = [1]
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Page 1") && !host.texts.contains("Inspect"))
        model.path = []
        host.flush()
        host.finishAnimations()
        #expect(!host.graph.canGoBack)
        host.tap("Tools")
        host.finishAnimations()
        #expect(host.texts.contains("Inspect"))
    }

    @Test func compactSplitViewDismissesTheCoveredColumnsMenu() throws {
        let model = Model()
        let column = Binding(get: { model.column }, set: { model.column = $0 })
        let host = TestHost(NavigationSplitView(preferredCompactColumn: column) {
            Menu("Tools") { Button("Inspect") {} }
        } detail: {
            Text("Detail")
        }.environment(\.horizontalSizeClass, .compact),
        size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        host.tap("Tools")
        host.finishAnimations()
        try #require(host.texts.contains("Inspect"))
        model.column = .detail
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Detail") && !host.texts.contains("Inspect"))
        model.column = .sidebar
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Tools") && !host.texts.contains("Inspect"))
    }

    @Test func navigatingBehindASheetLeavesTheSheetsMenuOpen() throws {
        let model = Model()
        let shown = Binding(get: { model.presented }, set: { model.presented = $0 })
        let host = stack(model) {
            Button("Open") { model.presented = true }.sheet(isPresented: shown) {
                Menu("Local") { Button("Inspect") {} }
            }
        }
        host.tap("Open")
        host.finishAnimations()
        host.tap("Local")
        host.finishAnimations()
        try #require(host.texts.contains("Inspect"))
        model.path = [1]
        host.flush()
        host.finishAnimations()
        #expect(model.presented && host.texts.contains("Page 1") && host.texts.contains("Inspect"))
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(model.presented && !host.texts.contains("Inspect") && model.path == [1])
    }

    @Test func changingDataAtTheSameLevelLeavesTheMenuOnItsPresenter() throws {
        let model = Model()
        let host = stack(model) { NavigationLink("Next", value: 1) }
        host.tap("Next")
        host.finishAnimations()
        try #require(host.texts.contains("Details"))
        host.tap("Details")
        host.finishAnimations()
        try #require(host.texts.contains("Reply"))
        model.path = [2]
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Page 2") && host.texts.contains("Reply"))
        model.path = []
        host.flush()
        host.finishAnimations()
        #expect(!host.texts.contains("Reply") && !host.graph.canGoBack)
    }

    @Test func popoverTracksItsSourceAgainAfterReturning() throws {
        struct Source: View {
            let model: Model
            @State var presented = false
            var body: some View {
                Button("Open") { presented = true }.popover(isPresented: $presented) {
                    Text("Callout").padding().presentationCompactAdaptation(.popover)
                }.offset(x: CGFloat(model.count))
            }
        }
        let model = Model()
        let host = stack(model) { Source(model: model) }
        host.tap("Open")
        host.finishAnimations()
        let initial = try #require(host.view(withText: "Callout")?.absoluteFrame)
        model.path = [1]
        host.flush()
        host.finishAnimations()
        model.count = 40
        host.flush()
        #expect(host.view(withText: "Callout")?.absoluteFrame == initial)
        model.path = []
        host.flush()
        host.finishAnimations()
        #expect(host.view(withText: "Callout")?.absoluteFrame == initial.offsetBy(dx: 40, dy: 0))
    }

    @Test(arguments: [PresentationAdaptation.popover, .sheet])
    func aPopoverKeepsItsOwnBindingWhenTheStackMoves(adaptation: PresentationAdaptation) throws {
        let model = Model()
        let shown = Binding(get: { model.presented }, set: { model.presented = $0 })
        let host = stack(model) {
            Button("Open") { model.presented = true }.popover(isPresented: shown) {
                Text("Callout").padding().presentationCompactAdaptation(adaptation)
            }
        }
        host.tap("Open")
        host.finishAnimations()
        let frame = try #require(host.view(withText: "Callout")?.absoluteFrame)
        model.path = [1]
        host.flush()
        host.finishAnimations()
        #expect(model.presented && host.texts.contains("Page 1"))
        #expect(host.view(withText: "Callout")?.absoluteFrame == frame)
        #expect(host.graph.handleBack())
        host.flush()
        host.finishAnimations()
        #expect(!model.presented && model.path == [1])
    }
}
