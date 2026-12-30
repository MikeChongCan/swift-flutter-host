import Foundation
import SwiftUIHeadless
import Testing

@MainActor
struct PresentationSizingTests {
    private struct ContentPadding: PresentationSizing {
        func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
            let content = root.sizeThatFits(.unspecified)
            return ProposedViewSize(width: content.width + 60, height: content.height + 40)
        }
    }

    @Test func namedSizesAndMeasuredProposalsReachDesktopChrome() throws {
        try checkCard(.automatic, expected: CGSize(width: 320, height: 160))
        try checkCard(.form, expected: CGSize(width: 580, height: 500))
        try checkCard(.page, expected: CGSize(width: 800, height: 700))
        try checkCard(.fitted, expected: CGSize(width: 120, height: 80))
        try checkCard(ContentPadding(), expected: CGSize(width: 180, height: 120))
    }

    private func checkCard<S: PresentationSizing>(_ sizing: S, expected: CGSize) throws {
        let host = TestHost(Text("Library").sheet(isPresented: .constant(true)) {
            Text("Details").frame(width: 120, height: 80)
                .presentationBackground(Color.red)
                .presentationSizing(sizing)
        }, size: CGSize(width: 1000, height: 920))
        host.finishAnimations()
        let actual = try #require(cardSize(in: host))
        #expect(actual == expected)
    }

    @Observable final class SheetState {
        var width: CGFloat = 120
        var height: CGFloat = 80
        var isPresented = true
    }

    private struct ChangingSheet: View {
        @Bindable var state: SheetState

        var body: some View {
            Text("Library").sheet(isPresented: $state.isPresented) {
                Text("Details").frame(width: 120, height: state.height)
                    .presentationBackground(Color.red)
                    .presentationSizing(.form.fitted(horizontal: false, vertical: true).sticky(vertical: true))
            }
        }
    }

    @Test func independentlyFittedHeightRetainsOnlyItsOwnPresentationHistory() throws {
        let state = SheetState()
        let host = TestHost(ChangingSheet(state: state), size: CGSize(width: 1000, height: 920))
        host.finishAnimations()
        let initial = try #require(cardSize(in: host))
        #expect(initial == CGSize(width: 580, height: 80))
        state.height = 175
        host.flush()
        let grown = try #require(cardSize(in: host))
        #expect(grown == CGSize(width: 580, height: 175))
        state.height = 46
        host.flush()
        let retained = try #require(cardSize(in: host))
        #expect(retained == grown)
        state.isPresented = false
        host.flush()
        host.finishAnimations()
        state.isPresented = true
        host.flush()
        host.finishAnimations()
        let reopened = try #require(cardSize(in: host))
        #expect(reopened == CGSize(width: 580, height: 46))
    }

    @Test(arguments: [false, true])
    func phoneUsesFittedSizeAndLeavesExplicitDetentInControl(explicitDetent: Bool) throws {
        let host = TestHost(Text("Library").sheet(isPresented: .constant(true)) {
            let details = Text("Details").frame(width: 240, height: 160).presentationSizing(.fitted)
            if explicitDetent { details.presentationDetents([.height(266)]) }
            else { details }
        }, size: CGSize(width: 402, height: 874), interfaceFamily: .phone)
        host.finishAnimations()
        let actual = try #require(phoneCardSize(in: host))
        let contentHeight: CGFloat = explicitDetent ? 266 : 160
        #expect(abs(actual.width - 224) < 0.01)
        #expect(abs(actual.height - contentHeight * 224 / 240) < 0.01)
    }

    @Test(arguments: [InterfaceFamily.phone, .desktop])
    func stickyHorizontalFittingSurvivesAWindowSizeChange(family: InterfaceFamily) throws {
        struct Screen: View {
            let state: SheetState

            var body: some View {
                Text("Library").sheet(isPresented: .constant(true)) {
                    Text("Details").frame(width: state.width, height: 80)
                        .presentationBackground(Color.red)
                        .presentationSizing(.form.fitted(horizontal: true, vertical: false).sticky(horizontal: true))
                }
            }
        }
        let state = SheetState()
        let wide = CGSize(width: 1000, height: 920)
        let host = TestHost(Screen(state: state), size: wide, interfaceFamily: family)
        let phoneMargins: CGFloat = family == .phone ? 16 : 0
        func width() throws -> CGFloat {
            let card = family == .phone ? phoneCardSize(in: host) : cardSize(in: host)
            return try #require(card).width + phoneMargins
        }
        host.finishAnimations()
        #expect(try width() == 120)
        state.width = 250
        host.flush()
        #expect(try width() == 250)
        state.width = 60
        host.resize(to: CGSize(width: 200, height: 920))
        #expect(try width() <= 200)
        host.resize(to: wide)
        #expect(try width() == 250)
    }

    @Test func popoverUsesMeasuredSizing() throws {
        let host = TestHost(Text("Library").popover(isPresented: .constant(true)) {
            Text("Details").frame(width: 120, height: 80)
                .presentationBackground(Color.red)
                .presentationSizing(ContentPadding())
        }, size: CGSize(width: 640, height: 700))
        host.finishAnimations()
        let actual = try #require(cardSize(in: host))
        #expect(actual == CGSize(width: 180, height: 120))
    }

    private func cardSize(in host: TestHost) -> CGSize? {
        let fill = Color.red.resolve(in: EnvironmentValues())
        return host.allViews.first {
            if case .shape(let shape) = $0.content { return shape.fill == fill }
            return false
        }?.frame.size
    }

    private func phoneCardSize(in host: TestHost) -> CGSize? {
        host.allViews.first { $0.node?.actions.sheetDrag != nil }?.frame.size
    }
}
