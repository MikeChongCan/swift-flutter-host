import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore

private struct SymbolTransitionPage: View {
    @State private var visible = false

    var body: some View {
        VStack {
            Button("Change") {
                withAnimation(.linear(duration: 1)) { visible.toggle() }
            }
            if visible {
                HStack {
                    Text("Status")
                    Image(systemName: "checkmark")
                    Image(systemName: "star").symbolEffectsRemoved()
                }
                .transition(AsymmetricTransition(
                    insertion: .symbolEffect(.drawOn.individually, options: .speed(2)),
                    removal: SymbolEffectTransition(effect: .disappear.up)))
            }
        }
    }
}

extension SessionTests {
    @Test func symbolTransitionHasItsOwnClockAndLeavesLabelGeometryAlone() throws {
        let host = session(SymbolTransitionPage())
        defer { host.tearDown() }
        let button = try #require(frame(host, 100).buttons.first)
        host.handle(.primary, node: button, a: 0)
        let insertion = frame(host, 101)
        #expect(insertion.reports.isEmpty)
        #expect(insertion.texts.values.contains("Status"))
        #expect(insertion.ignoredSymbolTransitions == [false, true])
        #expect(insertion.symbolPaints.map(\.recipe) == [6])
        let start = try #require(insertion.symbolTransitions.first)
        #expect(start.motion == 3 && start.grouping == 2 && start.visibility == 0)
        #expect(insertion.presentationScale[start.id] == 1)
        let middle = frame(host, 101.25)
        let sample = try #require(middle.symbolTransitions.last)
        #expect(sample.id == start.id && abs(sample.visibility - 0.5) < 0.01)
        #expect(middle.presentationScale[start.id] == 1)
        let end = frame(host, 101.51)
        #expect(end.symbolTransitions.last?.motion == 0)

        host.handle(.primary, node: button, a: 0)
        _ = frame(host, 102)
        let removal = frame(host, 102.5)
        let exit = try #require(removal.symbolTransitions.last)
        #expect(exit.id == start.id && exit.motion == 2 && abs(exit.visibility - 0.5) < 0.01)
        #expect(removal.presentationScale[start.id] == 1)
        _ = frame(host, 103.1)
        #expect(!host.requestFrame())
    }

    @Test func symbolTransitionAcceptsTheDefaultAndReportsAbsentStrokeData() {
        let automatic: SymbolEffectTransition = .symbolEffect
        let view = VStack {
            Image(systemName: "star").transition(automatic)
            Image(systemName: "star").transition(.symbolEffect(.drawOff))
            Image(systemName: "wifi").transition(.symbolEffect(.drawOn.byLayer))
        }
        let packet = frame(session(view), 100)
        #expect(packet.symbols.count == 3)
        #expect(packet.symbolPaints.map(\.recipe) == [3])
        #expect(packet.reports.filter { $0.contains("no stroke data") }.count == 1)
    }
}
