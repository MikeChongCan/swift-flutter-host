import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor struct TransitionClipTests {
    private struct Reveal: Shape {
        var animatableData: CGFloat
        let fromTrailing: Bool

        func path(in rect: CGRect) -> Path {
            let width = rect.width * animatableData * animatableData
            return Path(CGRect(x: fromTrailing ? rect.maxX - width : rect.minX, y: rect.minY, width: width, height: rect.height))
        }
    }

    private struct Window: ViewModifier {
        let fraction: CGFloat
        let trailing: Bool
        func body(content: Content) -> some View {
            content.clipShape(Reveal(animatableData: fraction, fromTrailing: trailing))
        }
    }

    @Observable fileprivate final class Model { var visible = false }

    private struct Screen: View {
        let model: Model
        var body: some View {
            ZStack {
                if model.visible {
                    HStack(spacing: 0) {
                        Color.red.frame(width: 50, height: 40)
                        Color.blue.frame(width: 50, height: 40)
                    }
                    .transition(.asymmetric(
                        insertion: .modifier(active: Window(fraction: 0, trailing: false), identity: Window(fraction: 1, trailing: false)),
                        removal: .modifier(active: Window(fraction: 0, trailing: true), identity: Window(fraction: 1, trailing: true))
                    ))
                }
            }
        }
    }

    @Test func clipsTheWholeViewUsingAnimatedShapeDataInBothDirections() throws {
        let model = Model()
        let host = TestHost(Screen(model: model), interfaceFamily: .phone)
        func clips() -> [CGRect] {
            host.allViews.compactMap {
                if case .effect(.clip(let path)) = $0.content { return path.boundingRect }
                return nil
            }
        }
        withAnimation(.linear(duration: 1)) { model.visible = true }
        host.flush()
        host.advance(by: 0.5)
        let entering = try #require(clips().first)
        #expect(clips().count == 1)
        #expect(entering.minX == 0 && abs(entering.width - 25) < 0.01)
        host.finishAnimations()
        #expect(clips().isEmpty)

        withAnimation(.linear(duration: 1)) { model.visible = false }
        host.flush()
        host.advance(by: 0.5)
        let leaving = try #require(clips().first)
        #expect(abs(leaving.minX - 75) < 0.01 && abs(leaving.width - 25) < 0.01)
        host.finishAnimations()
        #expect(clips().isEmpty)
    }
}
