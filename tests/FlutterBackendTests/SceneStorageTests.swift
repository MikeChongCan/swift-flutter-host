import CHost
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

private struct EntryPage: View {
    @SceneStorage("entry") var page = "home"
    let record: (String) -> Void

    var body: some View {
        Text(page)
            .onAppear { record("appear \(page)") }
            .onOpenURL { url in
                record("open \(url.absoluteString)")
                page = url.host ?? "invalid"
            }
    }
}

extension SessionTests {
    @Test func launchRouteBelongsOnlyToTheOriginalSceneAndNewLinksFollowRestoration() throws {
        var events: [String] = []
        func run(_ state: Data?, links: [String], expected: [String], page: String) -> Data? {
            events = []
            let host = session(EntryPage { events.append($0) })
            let previous = Session.current
            Session.current = host
            defer { Session.current = previous; host.tearDown() }
            if let state { host.graph.restoreSceneStorage(state) }
            // Flutter gives a recreated isolate the original launch route again.
            // Subsequent onNewIntent deliveries are distinct, even for identical URLs.
            for (index, link) in (["demo://first"] + links).enumerated() {
                let bytes = Array(link.utf8)
                _ = sf_event(host.id, 0, -71, index == 0 ? 1 : 0, 0, 0, bytes, Int32(bytes.count))
            }
            #expect(events.isEmpty)
            let first = frame(host, 100)
            let batch = frame(host, 101)
            #expect(events == expected)
            #expect((batch.texts.isEmpty ? first : batch).texts.values.contains(page))
            return host.graph.takeSceneStorage(limit: 8192)
        }
        let first = try #require(run(nil, links: [], expected: ["appear home", "open demo://first"], page: "first"))
        let next = try #require(run(first, links: ["demo://a"], expected: ["appear first", "open demo://a"], page: "a"))
        let last = try #require(run(next, links: ["demo://b", "demo://b"],
                                   expected: ["appear a", "open demo://b", "open demo://b"], page: "b"))
        #expect(run(last, links: [], expected: ["appear b"], page: "b") == nil)
        #expect(run(Data(), links: [], expected: ["appear home"], page: "home") == nil)
    }
}
