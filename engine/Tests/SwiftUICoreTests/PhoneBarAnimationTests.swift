import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

private struct HeightLabel: View, Animatable {
    var height: CGFloat
    var animatableData: CGFloat {
        get { height }
        set { height = newValue }
    }
    var body: some View { Text("Height \(Int(height))") }
}

@MainActor
struct PhoneBarAnimationTests {
    @Test func firstFrameDoesNotAnimateFromTheUnreservedHeight() {
        let host = TestHost(NavigationStack {
            GeometryReader { proxy in
                HeightLabel(height: proxy.size.height)
                    .transaction { $0.animation = .linear(duration: 1) }
                    .navigationTitle("Details")
                    .toolbar { ToolbarItem(placement: .bottomBar) { Button("Apply") {} } }
            }
        }, interfaceFamily: .phone)
        // The large title takes 106 points. The toolbar takes 44 plus 10 points of clearance.
        #expect(host.texts.contains("Height 440"))
        #expect(!host.graph.hasActiveAnimations)
        withAnimation(.linear(duration: 1)) { host.resize(to: CGSize(width: 400, height: 700)) }
        #expect(host.texts.contains("Height 440"))
        host.advance(by: 0.5)
        #expect(host.texts.contains("Height 490"))
        host.finishAnimations()
        #expect(host.texts.contains("Height 540"))
    }

    @Test func provisionalCancellationPreservesAnExistingAnimation() {
        let host = TestHost(EmptyView())
        let graph = host.graph
        let source = Attribute(graph.rootSubgraph, value: HeightLabel(height: 600))
        var animation: Animation? = .linear(duration: 1)
        let scope = AnimationScope(parent: nil, kind: .always { animation })
        let label = animatedIfNeeded(source, host: graph, scope: scope, subgraph: graph.rootSubgraph)
        #expect(label.value.height == 600)
        host.flush()
        source.setValue(HeightLabel(height: 500))
        #expect(label.value.height == 600)
        host.advance(by: 0.5)
        #expect(label.value.height == 550)
        host.flush()
        // Two evaluations in one update. The first must not cancel the visible motion.
        animation = nil
        source.setValue(HeightLabel(height: 400))
        #expect(label.value.height == 400)
        animation = .linear(duration: 1)
        source.setValue(HeightLabel(height: 500))
        #expect(label.value.height == 550)
        host.advance(by: 0.5)
        #expect(label.value.height == 500)
        #expect(!graph.hasActiveAnimations)
    }
}
