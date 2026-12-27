import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneListReviewTests {
    private func row(_ host: TestHost, _ title: String) throws -> HeadlessView {
        try #require(host.allViews.first { view in
            view.node?.actions.listGesture != nil && view.allDescendants.contains { $0.text == title }
        })
    }

    @Test(arguments: [true, false])
    func reorderMovesTheClipWithTheRow(grouped: Bool) throws {
        let list = List {
            ForEach(0..<4, id: \.self) { Text("Row \($0)").listRowBackground(Color.clear) }
                .onMove { _, _ in }
        }
        let host = grouped ? TestHost(list.listStyle(.insetGrouped), interfaceFamily: .phone)
                           : TestHost(list.listStyle(.plain), interfaceFamily: .phone)
        let bottom = try row(host, "Row 3").absoluteFrame.maxY
        for index in [0, 3] {
            let title = "Row \(index)"
            let item = try row(host, title)
            let gesture = try #require(item.node?.actions.listGesture)
            let start = item.absoluteFrame
            gesture.handle(3, translation: .zero)
            // Cross a neighbour, then leave the entire group while still in the viewport.
            for dy in [start.height * (index == 0 ? 1 : -1), bottom + 12 - start.minY] {
                gesture.handle(4, translation: CGSize(width: 0, height: dy))
                host.flush()
                let lifted = start.offsetBy(dx: 0, dy: dy)
                #expect(item.absoluteFrame == lifted)
                #expect((item.node?.actions.listGesture?.flags ?? 0) & 128 != 0)
                #expect(item.allDescendants.contains { child in
                    guard case .color(let color) = child.content else { return false }
                    return color.opacity == 1 && child.absoluteFrame == lifted
                })
                // Flutter draws the shadow before applying the gesture parent's clip.
                // Any outer slot clip would still cut the row or its shadow.
                let parent = try #require(item.superview)
                #expect(parent.absoluteFrame == lifted)
                guard case .effect(.clip) = parent.content else {
                    Issue.record("Missing row clip")
                    continue
                }
                var ancestor = parent.superview
                while let view = ancestor {
                    if case .scrollView = view.content { break }
                    if case .effect(.clip) = view.content {
                        #expect(view.absoluteFrame.contains(lifted.insetBy(dx: -4, dy: -6)))
                    }
                    ancestor = view.superview
                }
            }
            gesture.handle(6, translation: .zero)
            host.flush()
            #expect(item.absoluteFrame == start)
        }
    }

    @Test(arguments: [true, false])
    func heldRowSurvivesAutoScrollUntilDropOrCancel(drop: Bool) throws {
        var moves: [Int] = []
        let host = TestHost(List {
            ForEach(0..<50, id: \.self) { Text("Row \($0)") }
                .onMove { source, destination in
                    #expect(source == IndexSet(integer: 0))
                    moves.append(destination)
                }
        }, size: CGSize(width: 400, height: 208), interfaceFamily: .phone)
        let first = try row(host, "Row 0")
        let gesture = try #require(first.node?.actions.listGesture)
        let height = first.frame.height
        gesture.handle(3, translation: .zero)
        gesture.handle(4, translation: CGSize(width: 0, height: height * 3))
        host.flush()
        host.scroll(to: CGPoint(x: 0, y: height * 10))
        // The backend includes scroll displacement in the total drag distance.
        let delta = CGSize(width: 0, height: height * 13 + 1)
        gesture.handle(4, translation: delta)
        host.flush()
        #expect(host.texts.contains("Row 13"))
        #expect(!host.texts.contains("Row 1"))
        #expect(host.allViews.contains { $0 === first })
        #expect(!host.graph.needsUpdate)
        gesture.handle(drop ? 5 : 6, translation: delta)
        host.flush()
        #expect(moves == (drop ? [14] : []))
        #expect(!host.texts.contains("Row 0"))
        #expect(!host.graph.needsUpdate)
    }

    @Test func swipeCanReverseAfterCrossingTheClosedPosition() throws {
        var actions: [String] = []
        let host = TestHost(List {
            Text("Leading").swipeActions(edge: .leading) { Button("Pin") { actions.append("pin") } }
            Text("Trailing").swipeActions { Button("Flag") { actions.append("flag") } }
        }, interfaceFamily: .phone)
        for (name, direction) in [("Leading", CGFloat(1)), ("Trailing", CGFloat(-1))] {
            let item = try row(host, name)
            let gesture = try #require(item.node?.actions.listGesture)
            gesture.handle(0, translation: .zero)
            for x in [direction * 30, 0, -direction, direction * 70] {
                gesture.handle(1, translation: CGSize(width: x, height: 0))
                host.flush()
                #expect(item.children.last?.frame.minX == (x * direction < 0 ? 0 : x))
            }
            gesture.handle(2, translation: CGSize(width: direction * 400, height: 0))
            host.flush()
        }
        #expect(actions == ["pin", "flag"])
    }

    @Test func sectionKeepsItsEnvironmentInTheHeaderAndFooter() {
        struct Probe: View {
            let name: String
            @Environment(\.isEnabled) var enabled
            @Environment(\.tint) var tint
            var body: some View {
                Text("\(name) \(enabled ? "enabled" : "disabled") \(tint == .orange ? "orange" : "other")")
            }
        }
        let host = TestHost(List {
            Section {
                Text("Body")
            } header: {
                Probe(name: "Header")
            } footer: {
                Probe(name: "Footer")
            }
            .disabled(true)
            .tint(.orange)
        }, interfaceFamily: .phone)
        #expect(host.texts.contains("Header disabled orange"))
        #expect(host.texts.contains("Footer disabled orange"))
    }
}
