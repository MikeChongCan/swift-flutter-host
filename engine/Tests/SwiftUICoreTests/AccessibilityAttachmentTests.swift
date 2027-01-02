import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor @Suite(.serialized)
struct AccessibilityAttachmentTests {
    @Test func outerEnabledOverridesWinOnAChainedAttachmentAndAcrossPadding() throws {
        let host = TestHost(VStack {
            Image(systemName: "star")
                .accessibilityLabel("Inner").accessibilityLabel("Outer")
                .accessibilityValue("Old").accessibilityValue("Current")
                .accessibilityHint("First").accessibilityHint("Second")
                .accessibilityIdentifier("old").accessibilityIdentifier("new")
                .accessibilityRemoveTraits(.isButton).accessibilityAddTraits(.isButton)
            Image(systemName: "book")
                .accessibilityLabel("Inside").padding().accessibilityLabel("Outside")
                .accessibilityAddTraits(.isButton).accessibilityRemoveTraits(.isButton)
            Image(systemName: "leaf")
                .accessibilityLabel("Kept").accessibilityLabel("Ignored", isEnabled: false)
        })
        let properties = host.allViews.compactMap(\.accessibility)
        let star = try #require(properties.first { $0.label == "Outer" })
        #expect(star.value == "Current" && star.hint == "Second" && star.identifier == "new")
        #expect(star.traits.contains(.isButton) && !star.removedTraits.contains(.isButton))
        let book = try #require(properties.first { $0.label == "Outside" })
        #expect(!book.traits.contains(.isButton) && book.removedTraits.contains(.isButton))
        #expect(properties.contains { $0.label == "Kept" })
    }

    @Test func anAttachmentKeepsTheOriginalContentAndActions() throws {
        let log = ScrollLog()
        func describe<V: View>(_ view: V) -> ModifiedContent<V, AccessibilityAttachmentModifier> {
            view.accessibilityLabel(LocalizedStringResource("Route"))
                .accessibilityValue(Text("North"))
                .accessibilityHint("More directions")
                .accessibilityIdentifier("route")
                .accessibilityAddTraits(.isButton)
                .accessibilityRemoveTraits(.isImage)
                .accessibilityHidden(false)
                .accessibilitySortPriority(3)
                .accessibilityAction { log.events.append("open") }
                .accessibilityAction(named: "Reverse") { log.events.append("reverse") }
        }
        let attached = describe(Image(systemName: "arrow.up"))
        let host = TestHost(attached)
        let properties = try #require(host.allViews.compactMap(\.accessibility).first)
        #expect(properties.label == "Route")
        #expect(properties.value == "North")
        #expect(properties.hint == "More directions")
        #expect(properties.identifier == "route")
        #expect(properties.traits.contains(.isButton) && !properties.isHidden)
        #expect(properties.removedTraits.contains(.isImage) && properties.sortPriority == 3)
        try #require(properties.actions.first { $0.kind == .standard(.default) }).perform()
        try #require(properties.actions.first { $0.kind == .named("Reverse") }).perform()
        #expect(log.events == ["open", "reverse"])
    }

    @Test func retainedActionWithoutLabelUsesCurrentCapture() throws {
        let log = ScrollLog()
        struct Screen: View {
            let log: ScrollLog
            @State var step = 0
            var body: some View {
                let current = step
                Color.blue.accessibilityAction {
                    log.events.append("step \(current)")
                    step += 1
                }
            }
        }
        let host = TestHost(Screen(log: log))
        let action = try #require(host.allViews.compactMap(\.accessibility).first?.actions.first)
        action.perform()
        host.flush()
        action.perform()
        #expect(log.events == ["step 0", "step 1"])
    }

    @Test func retainedActionsReadTheNewHandlersFromTheSameAttachment() throws {
        let log = ScrollLog()
        struct Screen: View {
            var log: ScrollLog
            @State var count = 0
            var body: some View {
                let number = count
                let item: ModifiedContent<Color, AccessibilityAttachmentModifier> = Color.blue
                    .accessibilityLabel("Row")
                    .accessibilityAction { count += 1 }
                    .accessibilityAction(named: "Log") { log.events.append("log \(number)") }
                    .accessibilityAdjustableAction { log.events.append("\($0) \(number)") }
                    .accessibilityScrollAction { log.events.append("\($0) \(number)") }
                    .accessibilityZoomAction { log.events.append("\($0.direction) \(number)") }
                item
            }
        }
        let host = TestHost(Screen(log: log))
        let properties = try #require(host.allViews.compactMap(\.accessibility).first)
        let tap = try #require(properties.actions.first { $0.kind == .standard(.default) })
        let named = try #require(properties.actions.first { $0.kind == .named("Log") })
        let adjust = try #require(properties.actions.first { $0.kind == .adjust(.increment) })
        let scroll = try #require(properties.actions.first { $0.kind == .scroll(.top) })
        let zoom = try #require(properties.actions.first { $0.kind == .zoom(.zoomOut) })
        named.perform()
        tap.perform()
        host.flush()
        named.perform()
        adjust.perform()
        scroll.perform()
        zoom.perform()
        #expect(log.events == ["log 0", "log 1", "increment 1", "top 1", "zoomOut 1"])
    }

    @Test func anActionAloneRefreshesItsCaptureWithoutChangingItsKind() throws {
        struct Screen: View {
            let log: ScrollLog
            @State var index = 0
            var body: some View {
                let current = index
                Color.blue.accessibilityAction {
                    log.events.append("item \(current)")
                    index += 1
                }
            }
        }
        let log = ScrollLog()
        let host = TestHost(Screen(log: log))
        let properties = try #require(host.allViews.compactMap(\.accessibility).first)
        let action = try #require(properties.actions.first { $0.kind == .standard(.default) })
        action.perform()
        host.flush()
        action.perform()
        #expect(log.events == ["item 0", "item 1"])
    }

    @Test func removedAndRenamedActionsDoNotInvokeOldHandlers() throws {
        let log = ScrollLog()
        struct Screen: View {
            let log: ScrollLog
            @State var index = 0
            var body: some View {
                if index < 2 {
                    let key = "Step \(index)"
                    Text("Route")
                        .accessibilityAction(named: key) { log.events.append(key) }
                        .accessibilityAction { index += 1 }
                }
            }
        }
        let host = TestHost(Screen(log: log))
        let first = try #require(host.view(withText: "Route")?.accessibility)
        let tap = try #require(first.actions.first { $0.kind == .standard(.default) })
        let old = try #require(first.actions.first { $0.kind == .named("Step 0") })
        old.perform()
        tap.perform()
        host.flush()
        old.perform()
        let next = try #require(host.view(withText: "Route")?.accessibility?.actions.first { $0.kind == .named("Step 1") })
        next.perform()
        tap.perform()
        host.flush()
        #expect(host.texts.isEmpty)
        next.perform()
        #expect(log.events == ["Step 0", "Step 1"])
    }
}

extension AccessibilityAttachmentTests {
    @Test func helpIsOnlyAFallbackForAnExplicitHintInEitherOrder() {
        let host = TestHost(VStack {
            Text("A").help("Tip A").accessibilityHint("Hint A")
            Text("B").accessibilityHint("Hint B").help("Tip B")
            Text("C").help("Tip C").accessibilityHint("Off", isEnabled: false)
            Text("D").accessibilityHint("Inner").help("Tip D").accessibilityHint("Outer")
        })
        let attributes = host.allViews.compactMap(\.accessibility)
        #expect(attributes.contains { $0.help == "Tip A" && $0.hint == "Hint A" })
        #expect(attributes.contains { $0.help == "Tip B" && $0.hint == "Hint B" })
        #expect(attributes.contains { $0.help == "Tip C" && $0.hint == "Tip C" })
        #expect(attributes.contains { $0.help == "Tip D" && $0.hint == "Outer" })
    }
}
