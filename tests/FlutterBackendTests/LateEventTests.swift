import Foundation
import Observation
import Testing
@testable import FlutterBackend
@_spi(FlutterBackend) @testable import _SwiftUICore

@MainActor @Observable private final class Page {
    var shown = true
    var text = ""
    @ObservationIgnored var heard = 0
}

private enum Removal: CaseIterable { case transition, immediate, sheet, tab, row, sized }

private struct Pages: View {
    @Bindable var page: Page
    let removal: Removal
    @FocusState var focused: Bool

    var content: some View {
        ScrollView {
            VStack {
                TextField("Input", text: $page.text).focused($focused)
                Button("Tap") { page.heard += 1 }.accessibilityAction(named: "Speak") { page.heard += 1 }
                Toggle("Switch", isOn: .constant(false))
                Slider(value: .constant(0.5))
                Color.red.frame(height: 800).gesture(DragGesture().onChanged { _ in page.heard += 1 }.onEnded { _ in page.heard += 1 })
            }
        }
        .onScrollPhaseChange { _, _ in page.heard += 1 }
        .refreshable { page.heard += 1 }
    }

    var body: some View {
        VStack {
            Text(focused ? "focused" : "free")
            switch removal {
            case .transition, .immediate:
                if page.shown { content.disabled(!page.shown).transition(.opacity) }
            case .sized:
                if page.shown {
                    GeometryReader { proxy in content.font(proxy.size.height > 100 ? .body : .title).disabled(proxy.size.height < 1) }
                        .transition(.opacity)
                }
            case .sheet:
                Text("Base").sheet(isPresented: $page.shown) { content }
            case .tab:
                TabView(selection: Binding(get: { page.shown ? 0 : 1 }, set: { page.shown = $0 == 0 })) {
                    content.tabItem { Text("One") }.tag(0)
                    Text("Other").tabItem { Text("Two") }.tag(1)
                }
            case .row:
                List { ForEach(page.shown ? [1] : [], id: \.self) { _ in content.frame(height: 200) } }
            }
        }
    }
}

/// The scroll view's environment comes from the size that its page gets, and that depends on which views there are.
private struct Sized: View {
    let page: Page
    var body: some View {
        VStack {
            if page.shown {
                GeometryReader { proxy in
                    ScrollView { Text("Long").frame(height: 900) }.font(proxy.size.height > 100 ? .body : .title)
                }
            }
            Text("Below")
        }
    }
}

/// Dart learns of a removal with the next batch, or later: a view with an exit transition stays on the screen.
extension SessionTests {
    private static let events: [(Session.Event, [Double])] = [
        (.primary, [0]), (.submit, [0]), (.focusGained, [0]), (.focusLost, [0]), (.pressed, [1, 0]), (.setBool, [1]), (.setDouble, [0.3]),
        (.scrolled, [12]), (.scrollPhase, [0, 1, 2, 3, 4]),
        (.accessibilityAction, [0, 1, -1, -7, -10, -11, -12, -13, -40, -41, -42, -43, -50, -51, -52, -53, -60, -61, -62]),
    ]

    @Test(arguments: Removal.allCases) fileprivate func eventsForAViewThatIsGoneAreIgnored(_ removal: Removal) throws {
        let page = Page()
        let session = session(Pages(page: page, removal: removal))
        defer { session.tearDown() }
        var ids = Set(frame(session, 100).kinds.keys)
        for step in 1...8 { ids.formUnion(frame(session, 100 + Double(step) / 10).kinds.keys) }
        let scrolls = ids.filter { session.backend.node($0)?.actions.scrollPhase != nil }
        #expect(!scrolls.isEmpty)
        let gone = ids.compactMap { id in session.backend.node(id).map { (id, $0) } }
        if removal == .immediate { page.shown = false } else { withAnimation(.linear(duration: 1)) { page.shown = false } }
        _ = frame(session, 101)
        page.heard = 0
        for (id, node) in gone where node.isRemoved {
            for (event, values) in Self.events { for a in values { session.handle(event, node: id, a: a, b: 3, c: 0) } }
            #expect(node.actions.scrollPhase == nil && node.actions.primary == nil && node.accessibility?.actions.isEmpty != false)
        }
        _ = frame(session, 101.1)
        #expect(page.heard == 0 && page.text.isEmpty)
        if removal == .transition || removal == .immediate { #expect(gone.contains { $0.1.isRemoved && $0.1.targetContent != .empty }) }
    }

    @Test func aParkedTabRejectsQueuedEventsAndRestoresItsContent() throws {
        struct RetainedTabs: View {
            let page: Page

            var body: some View {
                TabView(selection: Binding(get: { page.shown ? 0 : 1 }, set: { page.shown = $0 == 0 })) {
                    Tab("First", systemImage: "1.circle", value: 0) {
                        ScrollView { Text("Retained").frame(height: 800) }
                            .onScrollPhaseChange { _, _ in page.heard += 1 }
                    }
                    Tab("Second", systemImage: "2.circle", value: 1) { Text("Another page") }
                }
            }
        }
        let page = Page()
        let session = session(RetainedTabs(page: page))
        defer { session.tearDown() }
        let scroll = try #require(frame(session, 100).scrolls.keys.first)
        page.shown = false
        _ = frame(session, 100.1)
        let retained = try #require(session.backend.node(scroll))
        #expect(retained.isParkedByLayout)
        session.handle(.scrollPhase, node: scroll, a: 2)
        #expect(page.heard == 0)
        page.shown = true
        _ = frame(session, 100.2)
        #expect(session.backend.node(scroll) === retained && !retained.isParkedByLayout)
        session.handle(.scrollPhase, node: scroll, a: 2)
        #expect(page.heard == 1)
    }

    /// The tap that closes a page and the end of its scroll come before one frame. What the handler reads brings the
    /// change up to date, which destroys the scroll view under it, and then it asks for a size that nobody had wanted before.
    @Test func aHandlerCanOutliveItsViewWhichItsOwnReadDestroys() throws {
        let page = Page()
        let session = session(Sized(page: page))
        defer { session.tearDown() }
        let batch = frame(session, 100)
        let scroll = try #require(batch.scrolls.keys.first)
        page.shown = false
        session.handle(.scrollPhase, node: scroll, a: 0)
        _ = frame(session, 100.1)
        #expect(session.backend.node(scroll)?.isRemoved != false)
    }

    @Test func aFieldThatGoesAwayWithTheFocusFreesIt() throws {
        let page = Page()
        let session = session(Pages(page: page, removal: .transition))
        defer { session.tearDown() }
        let field = try #require(frame(session, 100).fields.first)
        session.handle(.focusGained, node: field, a: 0)
        #expect(frame(session, 100.1).texts.values.contains("focused"))
        withAnimation(.linear(duration: 1)) { page.shown = false }
        let texts = [100.2, 100.3].map { frame(session, $0).texts.values }
        #expect(texts.contains { $0.contains("free") })
    }

    /// Any order of taps, scrolls, removals and late events.
    @Test func randomLateEventsNeverTrap() {
        for seed in UInt64(1)...(UInt64(ProcessInfo.processInfo.environment["LATE_SEEDS"] ?? "") ?? 40) {
            var random = SplitMix(state: seed)
            let page = Page()
            let session = session(Pages(page: page, removal: Removal.allCases.randomElement(using: &random)!))
            var ids = Set<Int32>(), scrolls = Set<Int32>(), time = 100.0
            func show() {
                time += [0.016, 0.1, 0.4].randomElement(using: &random)!
                let batch = frame(session, time)
                ids.formUnion(batch.kinds.keys)
                scrolls.formUnion(batch.scrolls.keys)
            }
            func send() {
                // Mostly to a scroll view: what it answers with is computed only then.
                let isScroll = Bool.random(using: &random)
                guard let id = (isScroll ? scrolls : ids).sorted().randomElement(using: &random),
                      let (event, values) = (isScroll ? Self.events.filter { $0.0 == .scrollPhase || $0.0 == .scrolled } : Self.events).randomElement(using: &random)
                else { return }
                session.handle(event, node: id, a: values.randomElement(using: &random)!, b: Double.random(in: 0...200, using: &random), c: 0)
            }
            show()
            for _ in 0..<40 {
                switch Int.random(in: 0..<6, using: &random) {
                case 0: withAnimation(.linear(duration: 0.3)) { page.shown.toggle() }
                    send() // before any frame
                case 1: page.shown.toggle()
                    send()
                case 2, 3: show()
                default: send()
                }
            }
            session.tearDown()
        }
    }
}

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9e3779b97f4a7c15
        var z = state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}
