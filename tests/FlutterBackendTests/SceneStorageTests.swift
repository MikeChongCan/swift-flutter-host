import Foundation
import Testing
@testable import FlutterBackend
@_spi(FlutterBackend) @testable import _SwiftUICore

@MainActor private final class SceneBindings {
    var count: Binding<Int>?
    var name: Binding<String?>?
    var path: Binding<Data>?
}

private struct SavedPage: View {
    @SceneStorage("count") var count = 0
    @SceneStorage("label") var label: String?
    @SceneStorage("route") var route = Data()
    let owner: SceneBindings

    var body: some View {
        VStack {
            Text("Count \(count) \(label ?? "-")")
            Peer()
        }.onAppear { owner.count = $count; owner.name = $label; owner.path = $route }
    }

    struct Peer: View {
        @SceneStorage("count") var number = 0
        var body: some View { Text("Peer \(number)") }
    }
}

extension SessionTests {
    @Test func sceneStorageRestoresASeparateGraphAndIgnoresAStaleBinding() throws {
        let original = SceneBindings()
        let host = session(SavedPage(owner: original))
        _ = frame(host, 100)
        #expect(host.graph.takeSceneStorage(limit: 8192) == nil)
        original.count?.wrappedValue = 9
        original.name?.wrappedValue = "北"
        original.path?.wrappedValue = try JSONEncoder().encode([5, 12])
        #expect(frame(host, 101).texts.values.contains("Peer 9"))
        let bytes = try #require(host.graph.takeSceneStorage(limit: 8192))
        #expect(host.graph.takeSceneStorage(limit: 8192) == nil)
        host.tearDown()

        let next = SceneBindings(), other = SceneBindings()
        let restored = session(SavedPage(owner: next)), fresh = session(SavedPage(owner: other))
        defer { restored.tearDown(); fresh.tearDown() }
        restored.graph.restoreSceneStorage(bytes)
        #expect(frame(restored, 200).texts.values.contains("Count 9 北"))
        #expect(frame(fresh, 200).texts.values.contains("Count 0 -"))
        original.count?.wrappedValue = 44
        #expect(next.count?.wrappedValue == 9)
        #expect(other.count?.wrappedValue == 0)
        let route = try #require(next.path?.wrappedValue)
        #expect(try JSONDecoder().decode([Int].self, from: route) == [5, 12])
        next.name?.wrappedValue = nil
        let updated = try #require(restored.graph.takeSceneStorage(limit: 8192))
        let reopened = session(SavedPage(owner: SceneBindings()))
        defer { reopened.tearDown() }
        reopened.graph.restoreSceneStorage(updated)
        #expect(frame(reopened, 300).texts.values.contains("Count 9 -"))
    }

    @Test func sceneStorageDiscardsBadOrOversizedSnapshots() {
        let owner = SceneBindings()
        let host = session(SavedPage(owner: owner))
        defer { host.tearDown() }
        host.graph.restoreSceneStorage(Data([0, 1]))
        let first = frame(host, 100)
        #expect(first.texts.values.contains("Count 0 -"))
        #expect(first.reports.contains(where: { $0.contains("unrecognized saved state") }))
        owner.path?.wrappedValue = Data(repeating: 1, count: 4096)
        #expect(host.graph.takeSceneStorage(limit: 512)?.isEmpty == true)
        _ = frame(host, 101)
        owner.path?.wrappedValue = Data()
        #expect(host.graph.takeSceneStorage(limit: 512)?.isEmpty == false)
    }
}
