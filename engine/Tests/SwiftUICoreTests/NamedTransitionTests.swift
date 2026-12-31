import Foundation
import Testing
import SwiftUIHeadless
@_spi(FlutterBackend) @testable import _SwiftUICore

@MainActor
struct NamedTransitionTests {
    @Test func namedPhasesCarryTheSameEffectsAsTheirErasedValues() {
        func check<T: Transition>(_ named: T, _ reference: AnyTransition) {
            let erased = AnyTransition(named)
            #expect(erased.insertion == reference.insertion)
            #expect(erased.removal == reference.removal)
        }
        check(IdentityTransition(), .identity)
        check(OpacityTransition(), .opacity)
        check(OffsetTransition(CGSize(width: 9, height: 4)), .offset(x: 9, y: 4))
        check(ScaleTransition(0.6, anchor: .leading), .scale(scale: 0.6, anchor: .leading))
        check(MoveTransition(edge: .top), .move(edge: .top))
        check(SlideTransition(), .slide)
        check(PushTransition(edge: .bottom), .push(from: .bottom))
        check(AsymmetricTransition(insertion: .opacity, removal: .push(from: .trailing)),
              .asymmetric(insertion: .opacity, removal: .push(from: .trailing)))
        #expect(!OpacityTransition.properties.hasMotion)
        #expect(AsymmetricTransition<OpacityTransition, MoveTransition>.properties.hasMotion)
    }

    @Test func pushMovesAndFadesTheActualInsertedView() throws {
        struct Page: View {
            let model: AnimModel
            var body: some View {
                if model.show {
                    Color.blue.frame(width: 100, height: 30).transition(PushTransition(edge: .bottom))
                }
            }
        }
        let model = AnimModel()
        model.show = false
        let host = TestHost(Page(model: model))
        withAnimation(.linear(duration: 1)) { model.show = true }
        host.flush()
        let fill = try #require(host.allViews.first { $0.isFill })
        #expect(fill.presentation.offset.height == 30 && fill.presentation.opacity == 0)
        host.advance(by: 0.5)
        #expect(abs(fill.presentation.offset.height - 15) < 0.1)
        #expect(abs(fill.presentation.opacity - 0.5) < 0.01)
        host.finishAnimations()
        withAnimation(.linear(duration: 1)) { model.show = false }
        host.flush()
        host.advance(by: 0.5)
        #expect(abs(fill.presentation.offset.height + 15) < 0.1)
    }

    @Test func aReplacementSlidesBothIdentitiesTogetherAfterSlowLayout() throws {
        struct Page: View {
            let model: AnimModel
            var body: some View {
                ZStack {
                    if model.show {
                        Color.blue.frame(width: 100, height: 30)
                            .id(model.other)
                            .transition(.slide)
                    }
                }
                .animation(.linear(duration: 1), value: model.other)
            }
        }
        let model = AnimModel()
        let host = TestHost(Page(model: model), interfaceFamily: .phone)
        let old = try #require(host.allViews.first { $0.isFill })
        model.other = 1
        host.flush()
        let new = try #require(host.allViews.first { $0.isFill && $0 !== old })
        let renderer = host.graph.renderer
        #expect(renderer.hasNewEntrances)
        renderer.submittedEntrances(at: 0.12, interval: 1.0 / 60)
        host.advance(by: 0.08)
        #expect(old.presentation.offset.width == 0)
        host.advance(by: 0.06)
        #expect(old.presentation.offset.width != 0)
        #expect(abs(abs(old.presentation.offset.width - new.presentation.offset.width) - 100) < 0.001)
        host.finishAnimations()
        #expect(!host.allViews.contains { $0 === old })
        #expect(new.presentation.isIdentity)

        withAnimation(.linear(duration: 1)) { model.show = false }
        host.flush()
        #expect(!renderer.hasNewEntrances)
        host.advance(by: 0.5)
        #expect(abs(abs(new.presentation.offset.width) - 50) < 0.001)
    }

    @Test func newDescendantMovesWithItsGeometryGroup() throws {
        struct Page: View {
            let model: AnimModel
            var body: some View {
                ZStack {
                    Text("Existing")
                    if model.wide { Text("New") }
                }
                .frame(width: 100, height: 60)
                .geometryGroup()
                .frame(width: 300, height: 60, alignment: model.wide ? .trailing : .leading)
            }
        }
        let model = AnimModel()
        let host = TestHost(Page(model: model))
        let existing = try #require(host.view(withText: "Existing"))
        let before = existing.absoluteFrame.midX
        withAnimation(.linear(duration: 1)) { model.wide = true }
        host.flush()
        let inserted = try #require(host.view(withText: "New"))
        #expect(abs(inserted.absoluteFrame.midX - before) < 0.1)
        host.advance(by: 0.5)
        #expect(abs(inserted.absoluteFrame.midX - before - 100) < 0.1)
        #expect(inserted.absoluteFrame.midX == existing.absoluteFrame.midX)
        host.finishAnimations()
        #expect(abs(inserted.absoluteFrame.midX - before - 200) < 0.1)
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func scopedTransactionOnlyChangesTheSuppliedModifiers() throws {
        struct Page: View {
            let model: AnimModel
            var body: some View {
                Color.blue.frame(width: model.wide ? 200 : 100, height: 24)
                    .transaction({ $0.animation = nil }) { content in
                        content.opacity(model.wide ? 0.75 : 0.25)
                    }
            }
        }
        let model = AnimModel()
        let host = TestHost(Page(model: model))
        withAnimation(.linear(duration: 1)) { model.wide = true }
        host.flush()
        let fill = try #require(host.allViews.first { $0.isFill })
        let parent = try #require(fill.superview)
        #expect(parent.content == .effect(.opacity(0.75)))
        #expect(fill.frame.width == 100)
        host.advance(by: 0.5)
        #expect(abs(fill.frame.width - 150) < 0.1)
    }
}
