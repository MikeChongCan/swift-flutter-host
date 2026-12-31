import Foundation
import SwiftUIHeadless
import Testing
@_spi(FlutterBackend) @testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct SceneNavigationTests {
    private func reopen<V: View>(_ view: V, snapshot: Data) -> TestHost {
        TestHost(interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: view, backend: backend)
            graph.restoreSceneStorage(snapshot)
            return graph
        }
    }

    private func snapshot(_ screen: TestHost) throws -> Data {
        screen.finishAnimations()
        let data = try #require(screen.graph.takeSceneStorage(limit: 128 * 1024))
        screen.graph.tearDown()
        return data
    }

    @Test func restoredBindingCanPopAndReopen() throws {
        struct Root: View {
            @SceneStorage("page") var page: Int?
            @SceneStorage("next") var next = false
            var body: some View {
                NavigationStack {
                    Button("Open") { page = 28 }
                        .navigationDestination(item: $page) { value in
                            Button("Item \(value)") { next = true }
                                .navigationDestination(isPresented: $next) { Text("More") }
                        }
                }
            }
        }
        let screen = TestHost(Root(), interfaceFamily: .phone)
        screen.tap("Open")
        screen.finishAnimations()
        #expect(screen.texts.contains("Item 28"))
        screen.tap("Item 28")
        screen.finishAnimations()
        #expect(screen.texts.contains("More"))
        let next = reopen(Root(), snapshot: try snapshot(screen))
        next.finishAnimations()
        #expect(next.texts.contains("More"))
        #expect(next.graph.handleBack())
        next.flush()
        next.finishAnimations()
        #expect(!next.texts.contains("More"))
        #expect(next.texts.contains("Item 28"))
        next.tap("Item 28")
        next.finishAnimations()
        #expect(next.texts.contains("More"))
        #expect(next.graph.handleBack())
        next.flush()
        next.finishAnimations()
        #expect(next.graph.handleBack())
        next.flush()
        next.finishAnimations()
        #expect(!next.graph.canGoBack)
        let closed = reopen(Root(), snapshot: try snapshot(next))
        closed.finishAnimations()
        #expect(!closed.graph.canGoBack)
        #expect(!closed.texts.contains("More"))
        #expect(!closed.texts.contains("Item 28"))
    }

    @Test func restoredTypedPathPreservesOrderAndDepth() throws {
        struct Root: View {
            @SceneStorage("stack") var stack: [Int] = []
            var body: some View {
                NavigationStack(path: $stack) {
                    Button("Open") { stack = [15, 8, 15] }
                        .navigationDestination(for: Int.self) { value in Text("Step \(value)") }
                }
            }
        }
        let screen = TestHost(Root(), interfaceFamily: .phone)
        screen.tap("Open")
        let next = reopen(Root(), snapshot: try snapshot(screen))
        next.finishAnimations()
        #expect(next.texts.filter { $0 == "Step 15" }.count == 2)
        #expect(next.graph.handleBack())
        next.flush()
        next.finishAnimations()
        #expect(next.texts.filter { $0 == "Step 15" }.count == 1)
        #expect(next.texts.contains("Step 8"))
        let last = reopen(Root(), snapshot: try snapshot(next))
        last.finishAnimations()
        #expect(last.texts.contains("Step 8"))
        #expect(last.graph.handleBack())
        last.flush()
        last.finishAnimations()
        #expect(last.texts.contains("Step 15"))
        #expect(!last.texts.contains("Step 8"))
        #expect(last.graph.handleBack())
        last.flush()
        last.finishAnimations()
        #expect(!last.graph.canGoBack)
    }
}

private enum UnsavedRoute: Hashable { case value }
enum SavedRoute: Codable, Hashable { case row(Int) }

extension SceneNavigationTests {
    @Test func publicPathEncodingAndUnsupportedValues() throws {
        var path = NavigationPath()
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let empty = try #require(path.codable)
        #expect(NavigationPath(empty).isEmpty)
        path.append(18)
        path.append("detail")
        let data = try encoder.encode(#require(path.codable))
        #expect(try decoder.decode([String].self, from: data) == ["Swift.String", "\"detail\"", "Swift.Int", "18"])
        var restored = NavigationPath(try decoder.decode(NavigationPath.CodableRepresentation.self, from: data))
        #expect(restored.count == 2)
        restored.removeLast()
        #expect(try decoder.decode([String].self, from: encoder.encode(#require(restored.codable))) == ["Swift.Int", "18"])
        restored.append(UnsavedRoute.value)
        #expect(restored.codable == nil)
        #expect(throws: DecodingError.self) {
            try decoder.decode(NavigationPath.CodableRepresentation.self, from: Data(#"["Swift.Int"]"#.utf8))
        }
    }

    @Test func mixedPathRestoresThroughTheRegisteredDestinations() throws {
        struct Root: View {
            @SceneStorage("routes") var saved: NavigationPath.CodableRepresentation?
            var path: Binding<NavigationPath> {
                Binding(get: { saved.map(NavigationPath.init) ?? NavigationPath() }, set: { saved = $0.codable })
            }
            var body: some View {
                NavigationStack(path: path) {
                    Button("Open") {
                        var next = NavigationPath()
                        next.append(SavedRoute.row(41))
                        next.append("done")
                        path.wrappedValue = next
                    }
                    .navigationDestination(for: SavedRoute.self) { route in
                        switch route { case let .row(id): Text("Row \(id)") }
                    }
                    .navigationDestination(for: String.self) { value in Text("Result \(value)") }
                }
            }
        }
        let screen = TestHost(Root(), interfaceFamily: .phone)
        screen.tap("Open")
        let next = reopen(Root(), snapshot: try snapshot(screen))
        next.finishAnimations()
        #expect(next.texts.contains("Result done"))
        #expect(next.graph.handleBack())
        next.flush()
        next.finishAnimations()
        #expect(next.texts.contains("Row 41"))
        #expect(!next.texts.contains("Result done"))
        let last = reopen(Root(), snapshot: try snapshot(next))
        last.finishAnimations()
        #expect(last.texts.contains("Row 41"))
        #expect(!last.texts.contains("Result done"))
        #expect(last.graph.handleBack())
        last.flush()
        last.finishAnimations()
        #expect(!last.graph.canGoBack)
    }
}
