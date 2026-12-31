import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneBottomBarBackdropTests {
    @Test(arguments: [ColorScheme.light, .dark])
    func opaqueCapsuleStaysWithTheButtonWhileContentScrolls(scheme: ColorScheme) throws {
        var tapped = false
        let host = TestHost(NavigationStack {
            ScrollView {
                VStack {
                    ForEach(0..<40) { row in Text("Line \(row)") }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") {} }
                ToolbarItem(placement: .bottomBar) { Button("Apply") { tapped = true } }
            }
        }.environment(\.colorScheme, scheme), interfaceFamily: .phone)
        func button(_ label: String) throws -> HeadlessView {
            try #require(host.allViews.first { $0.accessibility?.label == label && $0.node?.actions.primary != nil })
        }
        func opaqueCapsule(_ button: HeadlessView) -> HeadlessView? {
            button.allDescendants.first { view in
                guard case .shape(let shape) = view.content, shape.fill?.opacity == 1 else { return false }
                return shape.path == Capsule().path(in: CGRect(origin: .zero, size: button.absoluteFrame.size))
            }
        }
        let bottom = try button("Apply")
        let top = try button("Close")
        let frame = bottom.absoluteFrame
        #expect(frame.height == 44 && frame.maxY == 600 - PhoneMetrics.inlineBarGap)
        #expect(opaqueCapsule(top) == nil)
        #expect(opaqueCapsule(bottom)?.absoluteFrame == frame)
        host.scroll(to: CGPoint(x: 0, y: 80))
        #expect(opaqueCapsule(bottom)?.absoluteFrame == frame)
        host.tap("Apply")
        #expect(tapped)
        #expect(host.backend.unsupported.isEmpty)
    }
}
