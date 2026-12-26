import Foundation
import SwiftUIHeadless
import Testing

@MainActor
@Suite(.serialized)
struct SymbolLayoutTests {
    @Test func headlessKeepsItsSquareAndBottomBaseline() throws {
        let host = TestHost(HStack(alignment: .firstTextBaseline) {
            Image(systemName: "star.fill")
            Text("a")
        }.font(.system(size: 17)))
        let icons = host.allViews.filter { if case .image = $0.content { return true }; return false }
        let icon = try #require(icons.first)
        let title = try #require(host.view(withText: "a"))
        #expect(icon.frame.size == CGSize(width: 21, height: 21))
        #expect(icon.absoluteFrame.maxY == title.absoluteFrame.minY + 16)
    }
}
