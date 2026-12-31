import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Observable
private final class MenuRoutes {
    var path = [Int]()
    var other = [Int]()
    var sheet = false
    var selections = 0
}

@MainActor
struct NavigationMenuLifetimeTests {
    private struct Pages: View {
        @Bindable var routes: MenuRoutes

        var body: some View {
            NavigationStack(path: $routes.path) {
                VStack {
                    Text("Sample").contextMenu {
                        Button("Reset") { routes.selections = 0 }
                        Menu("Color") {
                            Button("Blue") { routes.selections += 1 }
                        }
                    }
                    Menu("Options") {
                        Button("Apply") { routes.selections += 1 }
                    }
                }
                .sheet(isPresented: $routes.sheet) { Text("Inspector") }
                .navigationDestination(for: Int.self) { number in
                    VStack {
                        Text("Page \(number)")
                        Menu("Tools") {
                            Button("Adjust") { routes.selections += 1 }
                                .menuActionDismissBehavior(.disabled)
                        }
                    }
                    // Each destination owns its presenter, even at the same depth.
                    .id(number)
                }
            }
        }
    }

    private struct Pair: View {
        @Bindable var routes: MenuRoutes

        var body: some View {
            HStack {
                Pages(routes: routes)
                NavigationStack(path: $routes.other) {
                    Text("Second").navigationDestination(for: Int.self) { _ in Text("Other page") }
                }
            }
        }
    }

    private func settle(_ host: TestHost) {
        host.flush()
        host.finishAnimations()
    }

    @Test func externalPushClosesBothMenuLevelsWithoutReopeningOnPop() throws {
        let routes = MenuRoutes()
        let host = TestHost(Pages(routes: routes), interfaceFamily: .phone)
        host.secondaryClick("Sample")
        settle(host)
        try #require(host.texts.contains("Color"))
        host.tap("Color")
        settle(host)
        try #require(host.graph.presentations.entries.value.count == 2)
        try #require(host.texts.contains("Blue"))
        routes.path = [1]
        settle(host)
        #expect(host.texts.contains("Page 1"))
        #expect(host.graph.presentations.entries.value.isEmpty)
        #expect(!host.texts.contains("Blue"))
        #expect(!host.texts.contains("Reset"))
        routes.path = []
        settle(host)
        #expect(host.texts.contains("Sample"))
        #expect(host.graph.presentations.entries.value.isEmpty)
        #expect(!host.texts.contains("Color"))
        #expect(routes.selections == 0)
    }

    @Test func plainMenuAndKeptOpenActionFollowThePage() throws {
        let routes = MenuRoutes()
        let host = TestHost(Pages(routes: routes), interfaceFamily: .phone)
        host.tap("Options")
        settle(host)
        try #require(host.texts.contains("Apply"))
        routes.path = [1]
        settle(host)
        #expect(host.graph.presentations.entries.value.isEmpty)
        #expect(!host.texts.contains("Apply"))
        host.tap("Tools")
        settle(host)
        try #require(host.texts.contains("Adjust"))
        host.tap("Adjust")
        settle(host)
        #expect(routes.selections == 1)
        #expect(host.texts.contains("Adjust"))
        routes.path = [2]
        settle(host)
        #expect(host.texts.contains("Page 2"))
        #expect(host.graph.presentations.entries.value.isEmpty)
        #expect(!host.texts.contains("Adjust"))
    }

    @Test func changingAnotherStackLeavesTheMenuActionLive() throws {
        let routes = MenuRoutes()
        let host = TestHost(Pair(routes: routes), interfaceFamily: .phone)
        host.tap("Options")
        settle(host)
        try #require(host.texts.contains("Apply"))
        routes.other = [1]
        settle(host)
        #expect(host.texts.contains("Other page"))
        #expect(host.graph.presentations.entries.value.count == 1)
        host.tap("Apply")
        settle(host)
        #expect(routes.selections == 1)
        #expect(host.graph.presentations.entries.value.isEmpty)
    }

    @Test func pushLeavesTheSheetPresented() throws {
        let routes = MenuRoutes()
        let host = TestHost(Pages(routes: routes), interfaceFamily: .phone)
        routes.sheet = true
        settle(host)
        try #require(host.texts.contains("Inspector"))
        routes.path = [1]
        settle(host)
        #expect(routes.sheet)
        #expect(host.texts.contains("Inspector"))
        #expect(host.graph.presentations.entries.value.count == 1)
    }
}
