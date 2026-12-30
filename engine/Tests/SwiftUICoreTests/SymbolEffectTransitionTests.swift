import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct SymbolEffectTransitionTests {
    @Test func directPhasesHideOnlyParticipatingSymbols() {
        let effect = SymbolEffectTransition(effect: .appear.down)
        let content = HStack {
            Text("Visible")
            Image(systemName: "star")
            Image(systemName: "circle").symbolEffectsRemoved()
        }
        for phase in [TransitionPhase.willAppear, .identity, .didDisappear] {
            let host = TestHost(effect.apply(content: content, phase: phase))
            #expect(host.texts == ["Visible"])
            let names = host.allViews.compactMap { view -> String? in
                guard case .image(let image) = view.content, case .system(let name) = image.source else { return nil }
                return name
            }
            #expect(names == (phase.isIdentity ? ["star", "circle"] : ["circle"]))
        }
    }

    @Test func unavailableRendererReportsTheRequestedMotion() {
        let host = TestHost(Image(systemName: "star").transition(.symbolEffect))
        #expect(host.backend.unsupported.contains("SymbolEffectTransition"))
    }
}
