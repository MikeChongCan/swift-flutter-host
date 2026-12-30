import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
struct ScrollBehaviorTests {
    private func scroll(_ host: TestHost) throws -> HeadlessView {
        try #require(host.allViews.first { if case .scrollView = $0.content { true } else { false } })
    }

    @Observable final class Model { var paged = true }

    @Test func switchingErasedTargetsKeepsLayoutFrames() throws {
        struct Page: View {
            let model: Model
            var body: some View {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(0..<12, id: \.self) { _ in Color.red.frame(height: 100) }
                    }.scrollTargetLayout()
                }
                .scrollTargetBehavior(model.paged ? AnyScrollTargetBehavior(.paging) : AnyScrollTargetBehavior(.viewAligned))
            }
        }
        let model = Model()
        let host = TestHost(Page(model: model), size: CGSize(width: 200, height: 175), interfaceFamily: .phone)
        let node = try scroll(host)
        let snap = try #require(node.node?.actions.scrollSnapTarget)
        #expect(snap(CGPoint(x: 0, y: 132))?.y == 175)
        model.paged = false
        host.flush()
        #expect(snap(CGPoint(x: 0, y: 132))?.y == 100)
        #expect(ScrollTargetAdjustment(AnyScrollTargetBehavior(.paging)) == ScrollTargetAdjustment(.paging))
    }

    @Test func propertiesLimitTheProjectionAfterTheDragAndReadEnvironment() throws {
        struct Short: ScrollTargetBehavior {
            func properties(context: PropertiesContext) -> Properties {
                var properties = Properties()
                properties.limitsScrolls = context.axes == .vertical && context.environment.layoutDirection == .rightToLeft
                return properties
            }

            func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
                if context.colorScheme == .dark { target.rect.origin.y += 13 }
            }
        }
        let behavior = AnyScrollTargetBehavior(Short())
        #expect(behavior.base is Short)
        #expect(!behavior.properties(context: .init(axes: .vertical, environment: EnvironmentValues())).limitsScrolls)
        let host = TestHost(ScrollView { Color.blue.frame(height: 2000) }
            .scrollTargetBehavior(behavior)
            .environment(\.colorScheme, .dark)
            .environment(\.layoutDirection, .rightToLeft),
            size: CGSize(width: 120, height: 200), interfaceFamily: .phone)
        let actions = try #require(try scroll(host).node?.actions)
        actions.scrollPhase?(.tracking)
        host.scroll(to: CGPoint(x: 0, y: 320))
        actions.settleScroll?(CGPoint(x: 0, y: 980), CGVector(dx: 0, dy: 1800))
        host.flush()
        #expect(try scroll(host).contentOffset.y == 533)
    }

    @Test func shortContentAlignmentAndInitialOffsetAreIndependent() throws {
        let host = TestHost(ScrollView { Color.blue.frame(height: 45) }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.center, for: .alignment),
            size: CGSize(width: 120, height: 160), interfaceFamily: .phone)
        guard case .scrollView(let model) = try scroll(host).content else { return }
        #expect(model.initialAnchor == .bottom)
        #expect(model.contentOrigin.y == 57.5)
        let right = TestHost(ScrollView(.horizontal) { Color.red.frame(width: 40) }
            .defaultScrollAnchor(.center)
            .defaultScrollAnchor(nil, for: .alignment)
            .environment(\.layoutDirection, .rightToLeft),
            size: CGSize(width: 150, height: 80), interfaceFamily: .phone)
        guard case .scrollView(let horizontal) = try scroll(right).content else { return }
        #expect(horizontal.contentOrigin.x == 110)
        #expect(horizontal.initialAnchor == .center)
    }

    @Test func anchoredResizeCanBeDisabledWithoutLosingTheUserPosition() throws {
        struct Page: View {
            let stored: LastValue<Binding<CGFloat>>
            @State var height: CGFloat = 400
            var body: some View {
                let _ = { stored.value = $height }()
                ScrollView { Color.blue.frame(height: height) }
                    .defaultScrollAnchor(.bottom, for: .sizeChanges)
            }
        }
        let state = LastValue<Binding<CGFloat>>()
        let host = TestHost(Page(stored: state), size: CGSize(width: 120, height: 100), interfaceFamily: .phone)
        let view = try scroll(host)
        host.scroll(to: CGPoint(x: 0, y: 300))
        let height = try #require(state.value)
        height.wrappedValue = 500
        host.flush()
        #expect(view.contentOffset.y == 400)
        host.resize(to: CGSize(width: 120, height: 160))
        #expect(view.contentOffset.y == 340)
        withTransaction(\.scrollContentOffsetAdjustmentBehavior, .disabled) { height.wrappedValue = 600 }
        host.flush()
        #expect(view.contentOffset.y == 340)
        host.scroll(to: CGPoint(x: 0, y: 150))
        height.wrappedValue = 700
        host.flush()
        #expect(view.contentOffset.y == 150)
        host.scroll(to: CGPoint(x: 0, y: 540))
        height.wrappedValue = 800
        host.flush()
        #expect(view.contentOffset.y == 640)
    }

    @Test(arguments: [true, false])
    func measuringAnOversizeRowAboveTheViewportHonorsTheTransaction(disabled: Bool) throws {
        let host = TestHost(ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(0..<60, id: \.self) { row in
                    Color.blue.frame(height: row == 9 ? 80 : 40)
                }
            }
        }, size: CGSize(width: 150, height: 120), interfaceFamily: .phone)
        host.scroll(to: CGPoint(x: 0, y: 400))
        withTransaction(\.scrollContentOffsetAdjustmentBehavior, disabled ? .disabled : .automatic) {
            host.scroll(to: CGPoint(x: 0, y: 360))
        }
        let view = try scroll(host)
        #expect(view.contentOffset.y == (disabled ? 360 : 400))
    }

    @Test func aTransactionOverridesThePositionModifierForJustOneWrite() throws {
        struct Page: View {
            let selection: LastValue<Binding<Int?>>
            @State var id: Int?
            var body: some View {
                let _ = { selection.value = $id }()
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(0..<20, id: \.self) { _ in Color.red.frame(height: 50) }
                    }.scrollTargetLayout()
                }.scrollPosition(id: $id, anchor: .top)
            }
        }
        let selection = LastValue<Binding<Int?>>()
        let host = TestHost(Page(selection: selection), size: CGSize(width: 120, height: 200), interfaceFamily: .phone)
        let id = try #require(selection.value)
        let view = try scroll(host)
        withTransaction(\.scrollTargetAnchor, .bottom) { id.wrappedValue = 8 }
        host.flush()
        #expect(view.contentOffset.y == 250)
        id.wrappedValue = 9
        host.flush()
        #expect(view.contentOffset.y == 450)
    }

    @Test func explicitReaderAnchorWinsOverTransactionDefault() throws {
        let reader = LastValue<ScrollViewProxy>()
        let host = TestHost(ScrollViewReader { proxy in
            let _ = { reader.value = proxy }()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(0..<20, id: \.self) { _ in Color.red.frame(height: 50) }
                }
            }
        }, size: CGSize(width: 120, height: 200), interfaceFamily: .phone)
        let proxy = try #require(reader.value)
        let view = try scroll(host)
        withTransaction(\.scrollTargetAnchor, .bottom) { proxy.scrollTo(8) }
        host.flush()
        #expect(view.contentOffset.y == 250)
        withTransaction(\.scrollTargetAnchor, .bottom) { proxy.scrollTo(8, anchor: .center) }
        host.flush()
        #expect(view.contentOffset.y == 325)
    }
}
