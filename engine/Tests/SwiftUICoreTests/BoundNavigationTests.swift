import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor @Observable
private final class BoundRoutes {
    var integers = [1]
    var path = NavigationPath()
}

@MainActor
@Suite(.serialized)
struct BoundNavigationTests {
    private func host<V: View>(_ view: V) -> TestHost {
        TestHost(size: CGSize(width: 390, height: 800), interfaceFamily: .phone) {
            ViewGraph(rootView: view, backend: $0)
        }
    }

    @Test func directLinksPushAndPopAboveTypedValues() {
        struct Root: View {
            @Bindable var routes: BoundRoutes
            var body: some View {
                NavigationStack(path: $routes.integers) {
                    Text("Root")
                        .navigationDestination(for: Int.self) { _ in
                            NavigationLink("Open") {
                                NavigationLink("Next") { Text("End") }
                            }
                        }
                }
            }
        }
        let routes = BoundRoutes()
        let screen = host(Root(routes: routes))
        screen.tap("Open")
        screen.finishAnimations()
        #expect(screen.texts.contains("Next"))
        screen.tap("Next")
        screen.finishAnimations()
        #expect(screen.texts.contains("End"))
        #expect(routes.integers == [1])
        for title in ["End", "Next"] {
            #expect(screen.graph.handleBack())
            screen.flush()
            screen.finishAnimations()
            #expect(!screen.texts.contains(title))
            #expect(routes.integers == [1])
        }
        #expect(screen.graph.handleBack())
        screen.flush()
        #expect(routes.integers.isEmpty)
    }

    @Test func replacingTypedDataDiscardsDirectPages() {
        struct Root: View {
            @Bindable var routes: BoundRoutes
            var body: some View {
                NavigationStack(path: $routes.integers) {
                    Text("Root")
                        .navigationDestination(for: Int.self) { _ in
                            NavigationLink("Open") { Text("Transient") }
                        }
                }
            }
        }
        let routes = BoundRoutes()
        let screen = host(Root(routes: routes))
        screen.tap("Open")
        screen.finishAnimations()
        #expect(screen.texts.contains("Transient"))
        for value in [2, 1] {
            routes.integers = [value]
            screen.flush()
            screen.finishAnimations()
            #expect(!screen.texts.contains("Transient"))
            #expect(screen.texts.contains("Open"))
        }
    }

    @Test func directLinksStayOutOfNavigationPath() {
        struct Root: View {
            @Bindable var routes: BoundRoutes
            var body: some View {
                NavigationStack(path: $routes.path) {
                    NavigationLink("Open") { Text("Direct") }
                }
            }
        }
        let routes = BoundRoutes()
        let screen = host(Root(routes: routes))
        screen.tap("Open")
        screen.finishAnimations()
        #expect(screen.texts.contains("Direct"))
        #expect(routes.path.isEmpty)
        #expect(screen.graph.handleBack())
        screen.flush()
        screen.finishAnimations()
        #expect(!screen.graph.canGoBack)
    }
}
