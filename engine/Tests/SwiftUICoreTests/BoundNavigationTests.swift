import Foundation
import Observation
import Testing
@_spi(FlutterBackend) @testable import _SwiftUICore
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

extension BoundNavigationTests {
    @Test func restoredNavigationRegistersTheNewHandlerBeforeTheNextLink() throws {
        struct Root: View {
            @SceneStorage("path") var path: [String] = []
            let log: (String) -> Void
            var body: some View {
                NavigationStack(path: $path) {
                    Text("Home")
                        .navigationDestination(for: String.self) { Text("Showing \($0)") }
                }
                .onAppear { log("appear \(path.last ?? "home")") }
                .onOpenURL { url in
                    log("open \(url.absoluteString)")
                    path = [url.host!]
                }
            }
        }
        var events: [String] = []
        func start(_ state: Data) -> TestHost {
            TestHost(interfaceFamily: .phone) { backend in
                let graph = ViewGraph(rootView: Root { events.append($0) }, backend: backend)
                graph.restoreSceneStorage(state)
                return graph
            }
        }
        _ = UnsupportedNotes.shared.take()
        // Android saved the activity but this scene had no values yet.
        let empty = start(Data())
        #expect(!UnsupportedNotes.shared.take().contains { $0.contains("unrecognized saved state") })
        #expect(AppRuntime.handleOpenURLs([URL(string: "demo://one")!]))
        empty.flush()
        empty.finishAnimations()
        let state = try #require(empty.graph.takeSceneStorage(limit: 8192))
        empty.graph.tearDown()
        let restored = start(state)
        defer { restored.graph.tearDown() }
        #expect(restored.texts.contains("Showing one"))
        #expect(AppRuntime.handleOpenURLs([URL(string: "demo://two")!]))
        restored.flush()
        restored.finishAnimations()
        #expect(restored.texts.contains("Showing two"))
        #expect(events == ["appear home", "open demo://one", "appear one", "open demo://two"])
    }
}
