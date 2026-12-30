import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct NestedScrollReaderTests {
    @Test func readerFindsBothTheOuterAndTheNestedTarget() throws {
        let host = TestHost(ScrollViewReader { proxy in
            VStack(spacing: 0) {
                Button("Across") { proxy.scrollTo("inner", anchor: .leading) }
                Button("Down") { proxy.scrollTo("outer", anchor: .top) }
                ScrollView {
                    VStack(spacing: 0) {
                        ScrollView(.horizontal) {
                            HStack(spacing: 0) {
                                Color.green.frame(width: 600, height: 40)
                                Text("East").id("inner")
                            }
                        }.frame(height: 40)
                        Color.green.frame(height: 800)
                        Text("South").id("outer")
                    }
                }
            }
        }, size: CGSize(width: 320, height: 440), interfaceFamily: .phone)
        let scrolls = host.allViews.filter { view in
            if case .scrollView = view.content { return true }
            return false
        }
        try #require(scrolls.count == 2)
        host.tap("Across")
        #expect(scrolls.contains { $0.contentOffset.x > 200 })
        host.tap("Down")
        #expect(scrolls.contains { $0.contentOffset.y > 400 })
    }

    @Test func horizontalRowDoesNotHideALazyListsOffscreenIDs() throws {
        let host = TestHost(ScrollViewReader { proxy in
            VStack(spacing: 0) {
                Button("Jump") { proxy.scrollTo(30, anchor: .center) }
                List {
                    ScrollView(.horizontal) { Text("Options") }
                    ForEach(0..<45, id: \.self) { index in Text("Item \(index)") }
                }
            }
        }, size: CGSize(width: 320, height: 440), interfaceFamily: .phone)
        let list = try #require(host.allViews.first { view in
            if case .scrollView = view.content { return true }
            return false
        })
        #expect(!host.texts.contains("Item 30"))
        host.tap("Jump")
        host.flush()
        #expect(list.contentOffset.y > 500)
        #expect(host.texts.contains("Item 30"))
    }
}
