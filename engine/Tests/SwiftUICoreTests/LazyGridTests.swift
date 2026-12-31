import Foundation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct LazyGridTests {
    @Test func adaptiveGridBuildsOnlyViewportLines() {
        final class Visits { var ids = Set<Int>() }
        let visits = Visits()
        let host = TestHost(ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 4) {
                ForEach(0..<500, id: \.self) { id in
                    let _ = visits.ids.insert(id)
                    Text("Cell \(id)").frame(height: 32)
                }
            }
        }, size: CGSize(width: 320, height: 180), interfaceFamily: .phone)
        #expect(visits.ids.count < 40)
        #expect(host.texts.contains("Cell 0") && host.texts.contains("Cell 2"))
        #expect(host.view(withText: "Cell 0")?.absoluteFrame.midY == host.view(withText: "Cell 2")?.absoluteFrame.midY)
        #expect(!host.texts.contains("Cell 45"))

        host.scroll(to: CGPoint(x: 0, y: 540))
        #expect(visits.ids.count < 80)
        #expect(host.texts.contains("Cell 45"))
        #expect(!host.texts.contains("Cell 0"))
        let first = host.view(withText: "Cell 45")?.absoluteFrame.midY
        let second = host.view(withText: "Cell 48")?.absoluteFrame.midY
        #expect(first != nil && second.map { $0 - (first ?? 0) } == 36)
    }

    @Test func readerFindsOffscreenCellsAfterChangingTracksAndKeepsCellState() {
        struct Tile: View {
            let id: Int
            @State private var visits = 0
            var body: some View {
                Button("Tile \(id):\(visits)") { visits += 1 }.frame(height: 40)
            }
        }
        let host = TestHost(ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack {
                    Button("First") { proxy.scrollTo(0, anchor: .top) }
                    Button("Jump") { proxy.scrollTo(150, anchor: .top) }
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                        ForEach(0..<240, id: \.self) { id in Tile(id: id) }
                    }
                }
            }
        }, size: CGSize(width: 320, height: 230))

        func offset() -> CGFloat? {
            for view in host.allViews {
                if case .scrollView(let scroll) = view.content { return scroll.requestedOffset?.y }
            }
            return nil
        }

        host.tap("Tile 2:0")
        host.tap("Jump")
        host.flush()
        #expect(host.texts.contains("Tile 150:0"))
        let threeColumnOffset = CGFloat(50 * 48)
        #expect(offset() == threeColumnOffset)
        #expect(!host.texts.contains("Tile 2:1"))

        host.resize(to: CGSize(width: 218, height: 230))
        host.tap("Jump")
        host.flush()
        #expect(host.texts.contains("Tile 150:0"))
        let twoColumnOffset = CGFloat(75 * 48)
        #expect(offset() == twoColumnOffset)

        host.tap("First")
        host.flush()
        let first = host.view(withText: "Tile 0:0")?.absoluteFrame.midY
        let retained = host.view(withText: "Tile 2:1")?.absoluteFrame.midY
        #expect(first != nil && retained.map { $0 - (first ?? 0) } == 48)
        #expect(!host.texts.contains("Tile 150:0"))
    }

    @Test func offscreenJumpRefinesToTheMountedCellAndUsesMeasuredPrecedingLines() throws {
        let host = TestHost(ScrollViewReader { proxy in
            VStack(spacing: 0) {
                HStack {
                    Button("First") { proxy.scrollTo(0, anchor: .top) }
                    Button("Jump") { proxy.scrollTo(301, anchor: .top) }
                }
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                        ForEach(0..<450, id: \.self) { id in
                            Text("Cell \(id)").frame(height: id == 297 ? 76 : id == 300 ? 90 : 40)
                        }
                    }
                }
            }
        }, size: CGSize(width: 320, height: 240))
        let scroll = try #require(host.allViews.first {
            if case .scrollView = $0.content { return true }
            return false
        })

        func checkAnchor(_ expected: CGFloat) throws {
            let target = try #require(host.view(withText: "Cell 301"))
            let requested: CGFloat?
            if case .scrollView(let model) = scroll.content { requested = model.requestedOffset?.y } else { requested = nil }
            let measuredTop = target.absoluteFrame.midY - scroll.absoluteFrame.minY - 20
            #expect(requested == expected)
            #expect(measuredTop == expected)
        }

        host.tap("Jump")
        host.flush()
        // The last line before the destination is still estimated. The short
        // destination cell is centered in its 90-point line.
        let estimated = CGFloat(100 * 48 + (90 - 40) / 2)
        try checkAnchor(estimated)
        #expect(!host.texts.contains("Cell 297"))

        host.scroll(to: CGPoint(x: 0, y: 4700))
        #expect(host.texts.contains("Cell 297"))
        host.tap("First")
        host.tap("Jump")
        host.flush()
        try checkAnchor(estimated + CGFloat(76 - 40))
    }

    @Test func horizontalGridBuildsOnlyVisibleColumns() {
        final class Visits { var ids = Set<Int>() }
        let visits = Visits()
        let host = TestHost(ScrollView(.horizontal) {
            LazyHGrid(rows: [GridItem(.fixed(32), spacing: 6), GridItem(.fixed(32))], spacing: 6) {
                ForEach(0..<300, id: \.self) { id in
                    let _ = visits.ids.insert(id)
                    Text("Item \(id)").frame(width: 30)
                }
            }
        }, size: CGSize(width: 216, height: 140))
        #expect(visits.ids.count < 35)
        #expect(host.texts.contains("Item 0"))
        #expect(!host.texts.contains("Item 100"))

        host.scroll(to: CGPoint(x: 1800, y: 0))
        let first = host.view(withText: "Item 100")?.absoluteFrame.midX
        let next = host.view(withText: "Item 102")?.absoluteFrame.midX
        #expect(first != nil && next.map { $0 - (first ?? 0) } == 36)
        #expect(!host.texts.contains("Item 0"))
        #expect(visits.ids.count < 60)
    }

    @Test func sectionChromeKeepsItsOwnLines() {
        let host = TestHost(ScrollView {
            LazyVGrid(columns: [GridItem(.fixed(88)), GridItem(.fixed(88))], spacing: 6) {
                Text("Before").frame(height: 28)
                Section {
                    Text("Left").frame(height: 28)
                    Text("Right").frame(height: 28)
                } header: {
                    Text("Heading").frame(height: 28)
                } footer: {
                    Text("Footer").frame(height: 28)
                }
            }
        }, size: CGSize(width: 240, height: 200))
        let frames = ["Before", "Heading", "Left", "Right", "Footer"].compactMap { host.view(withText: $0)?.absoluteFrame }
        #expect(frames.count == 5)
        if frames.count == 5 {
            #expect(frames[0].midY < frames[1].midY)
            #expect(frames[1].midY < frames[2].midY)
            #expect(frames[2].midY == frames[3].midY)
            #expect(frames[4].midY > frames[3].midY)
        }
    }
}

extension LazyGridTests {
    @Test func largeSectionsMeasureOnlyVisibleLinesAndSpanAllTracks() throws {
        final class Visits { var ids = Set<Int>() }
        let visits = Visits()
        let host = TestHost(ScrollView {
            LazyVGrid(columns: [GridItem(.fixed(80), spacing: 0), GridItem(.fixed(80))], spacing: 0) {
                Section {
                    ForEach(0..<101, id: \.self) { id in
                        let _ = visits.ids.insert(id)
                        Text("Tile \(id)").frame(height: 40)
                    }
                } header: {
                    Text("First").frame(maxWidth: .infinity).frame(height: 20)
                } footer: {
                    Text("End").frame(height: 30)
                }
                Section {
                    ForEach(101..<201, id: \.self) { id in
                        let _ = visits.ids.insert(id)
                        Text("Tile \(id)").frame(height: 40)
                    }
                } header: {
                    Text("Next").frame(height: 30)
                }
            }
        }, size: CGSize(width: 240, height: 182), interfaceFamily: .phone)
        #expect(visits.ids.count < 30)
        #expect(!host.texts.contains("End"))
        let firstCenter = try #require(host.view(withText: "First")?.absoluteFrame.midX)
        #expect(firstCenter == 120)
        host.scroll(to: CGPoint(x: 0, y: 2010))
        let last = try #require(host.view(withText: "Tile 100"))
        let footer = try #require(host.view(withText: "End"))
        let heading = try #require(host.view(withText: "Next"))
        let next = try #require(host.view(withText: "Tile 101"))
        let right = try #require(host.view(withText: "Tile 102"))
        #expect(footer.absoluteFrame.midY - last.absoluteFrame.midY == 35)
        #expect(heading.absoluteFrame.midY - footer.absoluteFrame.midY == 30)
        #expect(next.absoluteFrame.midY - heading.absoluteFrame.midY == 35)
        #expect(heading.absoluteFrame.midX == firstCenter)
        #expect(next.absoluteFrame.midX == last.absoluteFrame.midX)
        #expect(right.absoluteFrame.midX - next.absoluteFrame.midX == 80)
        #expect(visits.ids.count < 44)
        #expect(!host.texts.contains("First"))
    }

    @Test func dynamicRowsKeepIdentityAndReleaseTheWindowWhenHidden() {
        struct Tile: View {
            let id: Int
            @State private var active = false
            var body: some View {
                Button("Item \(id)\(active ? "*" : "")") { active.toggle() }.frame(height: 44)
            }
        }
        struct Page: View {
            let ids: [Int]?
            var body: some View {
                ScrollView {
                    if let ids {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 98), spacing: 4)]) {
                            ForEach(ids, id: \.self) { id in Tile(id: id) }
                        }
                    } else {
                        Text("Closed")
                    }
                }
            }
        }
        let host = TestHost(Page(ids: nil), size: CGSize(width: 350, height: 240), interfaceFamily: .phone)
        func set(_ ids: [Int]?) {
            host.graph.setRootView(Page(ids: ids))
            host.flush()
        }
        let items = Array(0..<200)
        set(items)
        host.tap("Item 2")
        set([-1] + items)
        #expect(host.texts.contains("Item 2*"))
        set([2, 1, 0] + items.dropFirst(3))
        #expect(host.texts.contains("Item 2*"))
        #expect(!host.texts.contains("Item -1"))
        set([0, 2] + items.dropFirst(3))
        for index in 0..<30 {
            host.resize(to: CGSize(width: index.isMultiple(of: 2) ? 230 : 350, height: 240))
            #expect(host.texts.contains("Item 2*"))
            #expect(!host.texts.contains("Item 1"))
            #expect(!host.texts.contains("Item 50"))
        }
        set(nil)
        let closed = host.graph.graph.liveAttributeCount
        for _ in 0..<10 {
            set(items)
            #expect(host.texts.contains("Item 2"))
            host.scroll(to: CGPoint(x: 0, y: 520))
            #expect(!host.texts.contains("Item 2"))
            host.scroll(to: .zero)
            set(nil)
            #expect(host.texts == ["Closed"])
        }
        #expect(host.graph.graph.liveAttributeCount == closed)
    }
}

extension LazyGridTests {
    @Test func reversedColumnsStartAfterZeroHeightContentAndAnOffscreenOrigin() throws {
        let host = TestHost(ScrollView {
            VStack(spacing: 0) {
                Color.clear.frame(height: 380)
                LazyVGrid(columns: [GridItem(.fixed(90), spacing: 10), GridItem(.fixed(90))], spacing: 0) {
                    Color.clear.frame(height: 0)
                    Color.clear.frame(height: 0)
                    ForEach(0..<200, id: \.self) { index in
                        Text("Card \(index)").frame(height: 40)
                    }
                }
            }
        }.environment(\.layoutDirection, .rightToLeft), size: CGSize(width: 240, height: 160))
        #expect(!host.texts.contains("Card 0"))
        host.scroll(to: CGPoint(x: 0, y: 380))
        let right = try #require(host.view(withText: "Card 0"))
        let left = try #require(host.view(withText: "Card 1"))
        #expect(right.absoluteFrame.midX - left.absoluteFrame.midX == 100)
        #expect(right.absoluteFrame.midY == left.absoluteFrame.midY)
        #expect(host.texts.contains("Card 7") && !host.texts.contains("Card 8"))
        host.scroll(to: .zero)
        #expect(!host.texts.contains("Card 0"))
    }
}
