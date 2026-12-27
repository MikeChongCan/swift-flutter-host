import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct TextAnimationTests {
    enum Change: CaseIterable, Sendable {
        case withAnimation, selection, drag, fling, keyboard
    }

    private struct Page: View {
        let list: Bool
        let change: Change
        @State private var selection = PresentationDetent.medium

        var body: some View {
            VStack {
                if list {
                    List { detentLabel }.listStyle(.plain)
                } else {
                    VStack(alignment: .leading) { detentLabel }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                if change == .withAnimation { changeButton }
            }
            .sheet(isPresented: .constant(change != .withAnimation)) {
                if change == .keyboard {
                    sheet.presentationBackground { Color.pink }
                } else {
                    sheet
                }
            }
        }

        private var detentLabel: some View {
            Text(selection == .large ? "Detent: large" : "Detent: medium")
                .font(.system(size: 20))
                .lineLimit(1)
        }

        private var sheet: some View {
            changeButton
                .presentationDetents([.medium, .large], selection: $selection)
        }

        private var changeButton: some View {
            Button("Change detent") {
                withAnimation(.linear(duration: 0.4)) {
                    selection = selection == .large ? .medium : .large
                }
            }
        }
    }

    @Test(arguments: [false, true], Change.allCases)
    func changedTextUsesItsLaidOutSizeThroughoutTheAnimation(list: Bool, change: Change) throws {
        let safe = EdgeInsets(top: 62, bottom: 34)
        let host = TestHost(size: CGSize(width: 402, height: 874), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: Page(list: list, change: change), backend: backend)
            graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
            return graph
        }
        host.finishAnimations()
        let label = try #require(host.view(withText: "Detent: medium"))
        let drag = host.allViews.compactMap { $0.node?.actions.sheetDrag }.first

        for expanding in [true, false] {
            switch change {
            case .withAnimation, .selection:
                host.tap("Change detent")
            case .drag, .fling:
                let action = try #require(drag)
                let direction: CGFloat = expanding ? -1 : 1
                let translation = direction * action.expansion * (change == .drag ? 0.58 : 0.12)
                let velocity = change == .drag ? 0 : direction * 1800
                action.handle(.began, translation: 0, velocity: 0)
                action.handle(.moved, translation: translation, velocity: 0)
                host.flush()
                action.handle(.ended, translation: translation, velocity: velocity)
                host.flush()
            case .keyboard:
                host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets(bottom: expanding ? 328 : 0))
                host.flush()
                if !expanding { host.tap("Change detent") }
            }

            let expected = expanding ? "Detent: large" : "Detent: medium"
            var largestWidthError: CGFloat = 0
            for frame in 0...60 {
                if frame > 0 { host.advance(by: 1.0 / 60) }
                guard case let .text(text) = label.content else {
                    Issue.record("The detent label lost its content")
                    return
                }
                try #require(text.string == expected, "Frame \(frame)")
                let width = host.backend.measureText(text, proposal: .unspecified).width
                largestWidthError = max(largestWidthError, abs(label.frame.width - width))
                if !host.graph.hasActiveAnimations { break }
            }
            #expect(largestWidthError < 0.01, "\(expected) width differed by \(largestWidthError) points")
            #expect(!host.graph.hasActiveAnimations)
            #expect(host.view(withText: expected) === label)
        }
    }

    @Test(arguments: [InterfaceFamily.desktop, .phone])
    func otherTextChangesStillAnimateTheirWidth(family: InterfaceFamily) throws {
        let initial = "abcdefghijklmnopqrst"
        let target = family == .phone ? initial : "abcdefgh"
        let host = TestHost(label(initial, width: 60), interfaceFamily: family)
        let text = try #require(host.view(withText: initial))
        #expect(text.frame.width == 60)

        withAnimation(.linear(duration: 1)) { host.graph.setRootView(label(target, width: 130)) }
        host.flush()
        host.advance(by: 0.5)
        let finalWidth: CGFloat = family == .phone ? 130 : 80
        #expect(text.text == target)
        #expect(abs(text.frame.width - (60 + finalWidth) / 2) < 0.01)
        host.finishAnimations()
        #expect(text.frame.width == finalWidth)
    }

    @Test(arguments: [false, true])
    func changingTheStringDuringLayoutMotionPreservesPositionAnimation(animated: Bool) throws {
        let initial = "abcdefghijklmnopqrst"
        let target = "ABCDEFGHIJKLMNOPQRST"
        let host = TestHost(label(initial, width: 60), interfaceFamily: .phone)
        let text = try #require(host.view(withText: initial))

        withAnimation(.linear(duration: 1)) {
            host.graph.setRootView(label(initial, width: 130, leading: 100))
        }
        host.flush()
        host.advance(by: 0.25)
        #expect(abs(text.frame.minX - 25) < 0.01)
        #expect(text.frame.width < 130)

        withAnimation(animated ? .linear(duration: 0.5) : nil) {
            host.graph.setRootView(label(target, width: 130, leading: 100))
        }
        host.flush()
        #expect(text.text == target)
        #expect(text.frame.width == 130)
        #expect(abs(text.frame.minX - 25) < 0.01)
        host.advance(by: 0.25)
        #expect(abs(text.frame.width - 130) < 0.01)
        #expect(abs(text.frame.minX - 50) < 0.01)
        host.finishAnimations()
        #expect(text.frame.minX == 100)
        #expect(text.frame.width == 130)
    }

    private func label(_ value: String, width: CGFloat, leading: CGFloat = 0) -> some View {
        Text(verbatim: value)
            .font(.system(size: 20))
            .lineLimit(1)
            .frame(width: width, alignment: .leading)
            .padding(.leading, leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
