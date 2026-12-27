import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
@Suite(.serialized)
struct LazyViewportTransitionTests {
    private let frameDuration = 1.0 / 60
    private let safe = EdgeInsets(top: 62, bottom: 34)

    enum Release: CaseIterable {
        case drag, fling, selection
    }

    private struct SheetScreen: View {
        @State private var detent = PresentationDetent.medium
        let bound: Bool
        let customBackground: Bool

        var body: some View {
            Text("Page").sheet(isPresented: .constant(true)) {
                Group {
                    if customBackground {
                        rows.scrollContentBackground(.hidden).presentationBackground { Color.blue }
                    } else {
                        rows
                    }
                }
                .interactiveDismissDisabled()
            }
        }

        @ViewBuilder private var rows: some View {
            if bound {
                list.presentationDetents([.medium, .large], selection: $detent)
            } else {
                list.presentationDetents([.medium, .large])
            }
        }

        private var list: some View {
            List {
                if bound {
                    Button("Select detent") {
                        withAnimation(.easeOut(duration: 0.22)) {
                            detent = detent == .medium ? .large : .medium
                        }
                    }
                }
                ForEach(0..<60) { item in Text("Item \(item)").frame(height: 52) }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func phoneSheet(bound: Bool, customBackground: Bool) -> TestHost {
        let host = TestHost(size: CGSize(width: 402, height: 874), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: SheetScreen(bound: bound, customBackground: customBackground),
                                  backend: backend)
            graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
            return graph
        }
        host.finishAnimations()
        return host
    }

    private func scrollView(in parent: HeadlessView) throws -> HeadlessView {
        try #require(parent.allDescendants.first {
            if case .scrollView = $0.content { return true }
            return false
        })
    }

    private func rows(in scroll: HeadlessView, visibleOnly: Bool = true) -> [HeadlessView] {
        let top = scroll.absoluteFrame.minY + scroll.contentOffset.y
        let bottom = top + scroll.frame.height
        return scroll.allDescendants.filter { row in
            guard row.text?.hasPrefix("Item ") == true else { return false }
            let frame = row.absoluteFrame
            return !visibleOnly || (frame.minY < bottom && frame.maxY > top)
        }
    }

    private func opacity(of row: HeadlessView, in scroll: HeadlessView) -> Double {
        sequence(first: row, next: { $0.superview }).prefix { $0 !== scroll }
            .reduce(1) { $0 * $1.presentation.opacity }
    }

    /// Checks the presented rows on every frame, including rows about to enter the clip.
    private func sample(_ host: TestHost, scroll: HeadlessView, expanding: Bool) {
        let initialRows = Set(rows(in: scroll).compactMap(\.text))
        let initialHeight = scroll.frame.height
        var visible = initialRows
        var heights = Set<CGFloat>()
        var faded: [String] = []
        for frame in 0...30 {
            visible.formUnion(rows(in: scroll).compactMap(\.text))
            heights.insert(scroll.frame.height)
            for row in rows(in: scroll, visibleOnly: false) {
                let alpha = opacity(of: row, in: scroll)
                if alpha != 1 && faded.count < 10 { faded.append("\(row.text ?? "") at frame \(frame): \(alpha)") }
            }
            if frame < 30 { host.advance(by: frameDuration) }
        }
        #expect(faded.isEmpty)
        #expect(heights.count > 2, "Sampled an animated viewport")
        #expect(!host.graph.hasActiveAnimations)
        if expanding {
            #expect(scroll.frame.height > initialHeight)
            #expect(!visible.subtracting(initialRows).isEmpty, "Previously clipped rows became visible")
        } else {
            #expect(scroll.frame.height < initialHeight)
        }
    }

    @Test(arguments: Release.allCases, [false, true])
    func sheetRowsStayOpaqueDuringDetentChanges(release: Release, customBackground: Bool) throws {
        let host = phoneSheet(bound: release == .selection, customBackground: customBackground)
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let scroll = try scrollView(in: sheet)
        let mediumHeight = scroll.frame.height
        let mediumDrag = try #require(sheet.node?.actions.sheetDrag)
        let travel = mediumDrag.expansion
        try #require(travel > 100)

        for ascending in [true, false] {
            if release == .selection {
                host.tap("Select detent")
            } else {
                let drag = try #require(sheet.node?.actions.sheetDrag)
                let direction: CGFloat = ascending ? -1 : 1
                let translation = direction * travel * (release == .drag ? 0.6 : 0.26)
                drag.handle(.began, translation: 0, velocity: 0)
                drag.handle(.moved, translation: translation, velocity: 0)
                host.flush()
                drag.handle(.ended, translation: translation, velocity: release == .fling ? direction * 1800 : 0)
            }
            host.flush()
            sample(host, scroll: scroll, expanding: ascending)
            if ascending {
                #expect(abs(sheet.absoluteFrame.minY - safe.top) < 0.001)
            } else {
                #expect(abs(scroll.frame.height - mediumHeight) < 0.001)
            }
        }
    }

    @Test(arguments: [false, true])
    func sheetRowsStayOpaqueWithKeyboard(customBackground: Bool) throws {
        let host = phoneSheet(bound: true, customBackground: customBackground)
        let scroll = try scrollView(in: host.root)
        let mediumHeight = scroll.frame.height
        withAnimation(.easeOut(duration: 0.22)) {
            host.graph.setSafeAreaInsets(container: EdgeInsets(top: safe.top), keyboard: EdgeInsets(bottom: 264))
        }
        host.flush()
        sample(host, scroll: scroll, expanding: true)

        // The keyboard holds the sheet at large while its selected detent changes.
        host.tap("Select detent")
        host.finishAnimations()
        withAnimation(.easeOut(duration: 0.22)) {
            host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
        }
        host.flush()
        sample(host, scroll: scroll, expanding: false)
        #expect(abs(scroll.frame.height - mediumHeight) < 0.001)
    }

    @Observable final class StackModel {
        var height: CGFloat = 100
        var ids = Array(0..<120)
    }

    private struct AnimatedViewport<Content: View>: View, Animatable {
        var height: CGFloat
        let content: Content
        var animatableData: CGFloat {
            get { height }
            set { height = newValue }
        }

        var body: some View { content.frame(height: height) }
    }

    private struct StackScreen: View {
        let model: StackModel
        var animatesLayout = true
        var rowTransition = AnyTransition.opacity

        var body: some View {
            if animatesLayout {
                AnimatedViewport(height: model.height, content: scroll)
            } else {
                scroll.frame(height: model.height)
            }
        }

        private var scroll: some View {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.ids, id: \.self) {
                        Text("Item \($0)").frame(height: 20).transition(rowTransition)
                    }
                }
            }
        }
    }

    @Test(arguments: [false, true])
    func lazyStackRowsStayOpaqueAsTheViewportGrowsAndScrolls(animatesLayout: Bool) throws {
        let model = StackModel()
        // An explicit transition must also be ignored for viewport motion in a render frame.
        let transition = animatesLayout ? AnyTransition.opacity.animation(.linear(duration: 0.1)) : .opacity
        let host = TestHost(StackScreen(model: model, animatesLayout: animatesLayout, rowTransition: transition),
                            interfaceFamily: .phone)
        host.finishAnimations()
        let scroll = try scrollView(in: host.root)
        withAnimation(.linear(duration: 0.35)) { model.height = 400 }
        host.flush()
        sample(host, scroll: scroll, expanding: true)
        try #require(host.view(withText: "Item 0") != nil)

        withAnimation(.linear(duration: 0.35)) {
            model.height = 100
            host.scroll(to: CGPoint(x: 0, y: 1600))
        }
        #expect(host.view(withText: "Item 0") == nil)
        #expect(host.view(withText: "Item 80") != nil)
        sample(host, scroll: scroll, expanding: false)
    }

    @Test func lazyStackDataInsertionKeepsItsTransition() throws {
        let model = StackModel()
        let host = TestHost(StackScreen(model: model, animatesLayout: false), interfaceFamily: .phone)
        let scroll = try scrollView(in: host.root)
        withAnimation(.linear(duration: 0.4)) {
            model.ids.insert(-1, at: 0)
            model.height = 400
        }
        host.flush()
        let inserted = try #require(host.view(withText: "Item -1"))
        let existing = try #require(host.view(withText: "Item 0"))
        let revealed = try #require(host.view(withText: "Item 10"))
        for frame in 0...24 {
            #expect(abs(opacity(of: inserted, in: scroll) - Double(frame) / 24) < 0.001)
            #expect(opacity(of: existing, in: scroll) == 1)
            #expect(opacity(of: revealed, in: scroll) == 1)
            if frame < 24 { host.advance(by: frameDuration) }
        }
    }
}
