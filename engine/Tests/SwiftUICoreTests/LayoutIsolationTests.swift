import Foundation
import Observation
import Testing
import _SwiftUICore
import SwiftUIHeadless

@Observable
final class OverlayModel {
    var badge = "1"
    var showBadge = true
    var title = "Title"
    var color = Color.red
}

struct Badge: View {
    let model: OverlayModel
    var body: some View {
        let _ = Counter.hit("Badge")
        Text(model.badge).padding(4)
    }
}

struct OverlayScreen: View {
    let model: OverlayModel
    var body: some View {
        let _ = Counter.hit("OverlayScreen")
        VStack {
            Text("Header")
            Text("Card")
                .padding()
                .overlay(alignment: .topTrailing) {
                    if model.showBadge { Badge(model: model) }
                }
            HStack {
                Text("Footer")
                Spacer()
                Text("Right")
            }
        }
    }
}

struct BackgroundScreen: View {
    let model: OverlayModel
    var body: some View {
        VStack {
            Text("Header")
            Text("Card")
                .padding()
                .background {
                    Text(model.badge).font(.title)
                }
            Text("Footer")
        }
    }
}

/// The central guarantee: work caused by a change inside an overlay/background stays inside it.
@MainActor
@Suite(.serialized)
struct LayoutIsolationTests {
    init() { Counter.reset() }

    private func assertConfinedToSecondary(_ host: TestHost, marker: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let outside = host.tracer.events(UpdateTracer.layoutKinds.union([.renderInsert, .renderRemove, .renderContent]))
            .filter { !$0.path.contains(marker) }
        #expect(outside.isEmpty, "layout/render work leaked outside \(marker): \(outside)", sourceLocation: sourceLocation)
        for text in ["Header", "Card", "Footer"] {
            if let view = host.view(withText: text) {
                #expect(view.frameUpdates == 0, "\(text) was re-framed", sourceLocation: sourceLocation)
            }
        }
    }

    @Test func overlayContentSizeChangeDoesNotLeak() throws {
        let model = OverlayModel()
        let host = TestHost(OverlayScreen(model: model))
        let before = try #require(host.view(withText: "1")).frame
        Counter.reset()
        host.resetTrace()

        model.badge = "12345"
        host.flush()

        let after = try #require(host.view(withText: "12345")).frame
        #expect(after.width > before.width)
        #expect(after.maxX == before.maxX) // still top-trailing aligned
        #expect(Counter["Badge"] == 1)
        #expect(Counter["OverlayScreen"] == 0)
        #expect(host.tracer.count(.sizeThatFits) > 0) // the overlay content did relayout...
        assertConfinedToSecondary(host, marker: "@overlay") // ...but nothing else did
    }

    @Test func overlayStructuralChangeDoesNotLeak() {
        let model = OverlayModel()
        let host = TestHost(OverlayScreen(model: model))
        host.resetTrace()
        model.showBadge = false
        host.flush()
        #expect(host.view(withText: "1") == nil)
        assertConfinedToSecondary(host, marker: "@overlay")

        host.resetTrace()
        model.showBadge = true
        host.flush()
        #expect(host.view(withText: "1") != nil)
        assertConfinedToSecondary(host, marker: "@overlay")
    }

    @Test func conditionalOverlayStacksOnlyBranchesWithSeveralViews() throws {
        struct Card: View {
            let model: OverlayModel
            var body: some View {
                Text("Card").frame(width: 120, height: 60)
                    .overlay(alignment: model.badge == "1" ? .topTrailing : .bottomLeading) {
                        if model.showBadge {
                            Text("One")
                        } else {
                            Text("Second")
                            Text("Third")
                        }
                    }
            }
        }
        let model = OverlayModel()
        let host = TestHost(Card(model: model), size: CGSize(width: 120, height: 60))
        let primary = try #require(host.view(withText: "Card"))
        let first = try #require(host.view(withText: "One"))
        #expect(first.absoluteFrame.maxX == 120 && first.absoluteFrame.minY == 0)
        #expect(host.tracer.count(.listUpdate) { $0.contains("@overlay") } == 0)
        model.showBadge = false
        host.flush()
        let second = try #require(host.view(withText: "Second"))
        let third = try #require(host.view(withText: "Third"))
        #expect(second.absoluteFrame.maxX == 120 && third.absoluteFrame.maxX == 120)
        #expect(second.absoluteFrame.minY == 0 && third.absoluteFrame.minY == 0)
        model.badge = "2"
        host.flush()
        #expect(second.absoluteFrame.minX == 0 && third.absoluteFrame.minX == 0)
        #expect(second.absoluteFrame.maxY == 60 && third.absoluteFrame.maxY == 60)
        model.showBadge = true
        host.flush()
        let last = try #require(host.view(withText: "One"))
        #expect(last.absoluteFrame.minX == 0 && last.absoluteFrame.maxY == 60)
        #expect(host.view(withText: "Card") === primary)
    }

    @Test func nestedBackgroundKeepsTheSelectedAlignment() throws {
        struct Card: View {
            let model: OverlayModel
            var body: some View {
                Text("Card").frame(width: 120, height: 60)
                    .background(alignment: .bottomTrailing) {
                        if model.showBadge {
                            if model.badge == "1" {
                                Text("One")
                            } else {
                                Text("Two")
                                Text("Three")
                            }
                        }
                    }
            }
        }
        let model = OverlayModel()
        let host = TestHost(Card(model: model), size: CGSize(width: 120, height: 60))
        let card = try #require(host.view(withText: "Card"))
        #expect(host.view(withText: "One")?.absoluteFrame.maxY == 60)
        model.badge = "2"
        host.flush()
        for text in ["Two", "Three"] {
            let layer = try #require(host.view(withText: text))
            #expect(layer.absoluteFrame.maxX == 120 && layer.absoluteFrame.maxY == 60)
        }
        model.showBadge = false
        host.flush()
        #expect(host.view(withText: "Two") == nil && host.view(withText: "Three") == nil)
        #expect(host.view(withText: "Card") === card)
    }

    @Test func backgroundContentChangeDoesNotLeak() {
        let model = OverlayModel()
        let host = TestHost(BackgroundScreen(model: model))
        host.resetTrace()
        model.badge = "a much longer background label"
        host.flush()
        #expect(host.view(withText: "a much longer background label") != nil)
        assertConfinedToSecondary(host, marker: "@background")
    }

    @Test func primaryChangeRepositionsOverlay() throws {
        // The reverse dependency must still work: the overlay follows its primary view.
        struct Screen: View {
            let model: OverlayModel
            var body: some View {
                Text(model.title).overlay(alignment: .trailing) { Text("!") }
            }
        }
        let model = OverlayModel()
        let host = TestHost(Screen(model: model), size: CGSize(width: 400, height: 100))
        let before = try #require(host.view(withText: "!")).absoluteFrame
        model.title = "A much longer title"
        host.flush()
        let title = try #require(host.view(withText: "A much longer title")).absoluteFrame
        let after = try #require(host.view(withText: "!")).absoluteFrame
        #expect(after.maxX == title.maxX)
        #expect(after.maxX != before.maxX)
    }

    @Test func fixedFrameIsALayoutBoundary() {
        struct Screen: View {
            let model: OverlayModel
            var body: some View {
                VStack {
                    Text("Header")
                    Text(model.badge).frame(width: 120, height: 40)
                    Text("Footer")
                }
            }
        }
        let model = OverlayModel()
        let host = TestHost(Screen(model: model))
        host.resetTrace()
        model.badge = "changed text"
        host.flush()
        #expect(host.tracer.count(.placement) { $0.hasSuffix("VStack") } == 0)
        #expect(host.tracer.count(.sizeThatFits) { $0.hasSuffix("VStack") } == 0)
        #expect(host.view(withText: "Header")!.frameUpdates == 0)
        #expect(host.view(withText: "Footer")!.frameUpdates == 0)
    }

    @Test func colorChangeNeverRelayouts() {
        struct Screen: View {
            let model: OverlayModel
            var body: some View {
                VStack {
                    Text("Header")
                    Text("Tinted").foregroundColor(model.color)
                }
            }
        }
        let model = OverlayModel()
        let host = TestHost(Screen(model: model))
        host.resetTrace()
        model.color = .blue
        host.flush()
        #expect(host.tracer.count(.sizeThatFits) == 0)
        #expect(host.tracer.count(.placement) == 0)
        #expect(host.tracer.count(.renderFrame) == 0)
        #expect(host.tracer.count(.renderContent) == 1)
    }

    @Test func siblingTextChangeOnlyReframesAffectedViews() {
        struct Screen: View {
            let model: OverlayModel
            var body: some View {
                VStack(alignment: .leading) {
                    Text("Header")
                    Text(model.title)
                    Text("Footer")
                }
            }
        }
        let model = OverlayModel()
        let host = TestHost(Screen(model: model), size: CGSize(width: 400, height: 400))
        host.resetTrace()
        model.title = "Title, but longer"
        host.flush()
        // Leading-aligned stack: the stack grows, so all rows move horizontally when re-centered,
        // but no view is re-rendered except the changed text.
        #expect(host.tracer.count(.renderContent) == 1)
    }
}
