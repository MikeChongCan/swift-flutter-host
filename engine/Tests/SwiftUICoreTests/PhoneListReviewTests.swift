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
}
