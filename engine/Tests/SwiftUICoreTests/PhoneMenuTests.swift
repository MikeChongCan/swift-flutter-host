import Foundation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
struct PhoneMenuTests {
    private final class Record { var events: [String] = [] }
    private let window = CGSize(width: 402, height: 874)

    private func host(_ view: some View) -> TestHost { TestHost(view, size: window, interfaceFamily: .phone) }

    /// A trigger with its center at the unit point.
    private func placed(_ view: some View, _ alignment: Alignment = .center) -> some View {
        view.buttonStyle(.plain).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
    }

    private func open(_ title: String, on host: TestHost) {
        host.tap(title)
        host.finishAnimations()
    }

    private func frame(_ text: String, in host: TestHost) throws -> CGRect {
        try #require(host.allViews.last { $0.text == text }, "no \(text)").absoluteFrame
    }

    private func color(_ text: String, in host: TestHost) throws -> Color.Resolved {
        let view = try #require(host.allViews.last { $0.text == text })
        guard case .text(let content) = view.content else { throw CancellationError() }
        return content.color
    }

    /// The card's outline on screen: the topmost scroll view, which takes all of the card.
    private func card(in host: TestHost) throws -> CGRect {
        try #require(host.allViews.last { if case .scrollView = $0.content { true } else { false } }).absoluteFrame
    }

    private func hairlines(in host: TestHost) -> [CGRect] {
        host.allViews.filter { view in
            if case .color = view.content { return view.frame.height > 0 && view.frame.height <= 1 && view.frame.width > 100 }
            return false
        }.map(\.absoluteFrame)
    }

    // MARK: Layout

    @Test func aMenuCoversItsTriggerAndOpensDown() throws {
        let host = host(placed(Menu("Actions") { Button("One") {}; Button("Two") {} }))
        let trigger = try frame("Actions", in: host)
        open("Actions", on: host)
        let card = try card(in: host)
        #expect(card.width == 250 && card.height == 2 * 44 + 20)
        #expect(abs(card.midX - trigger.midX) < 1, "\(card) \(trigger)")
        #expect(card.minY <= trigger.minY && card.minY > trigger.minY - 30)
        #expect(try frame("One", in: host).midY < frame("Two", in: host).midY)
        #expect(try abs(frame("Two", in: host).midY - frame("One", in: host).midY - 44) < 0.01)
        #expect(try abs(frame("One", in: host).minX - card.minX - 28) < 0.01)
        #expect(hairlines(in: host).isEmpty)
    }

    @Test(arguments: [LayoutDirection.leftToRight, .rightToLeft])
    func aCardStaysInsideTheSafeAreaAtEveryEdge(direction: LayoutDirection) throws {
        for alignment in [Alignment.topLeading, .topTrailing, .bottomLeading, .bottomTrailing] {
            let host = host(placed(Menu("Go") { Button("One") {}; Button("Two") {} }, alignment).environment(\.layoutDirection, direction))
            let safe = EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0)
            host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
            host.flush()
            let trigger = try frame("Go", in: host)
            open("Go", on: host)
            let card = try card(in: host)
            #expect(card.minX >= 8 && card.maxX <= window.width - 8)
            #expect(card.minY >= 67 && card.maxY <= window.height - 42)
            // On the trigger's side of the window, also from right to left.
            #expect((card.midX < window.width / 2) == (trigger.midX < window.width / 2), "\(alignment) \(direction) \(card) \(trigger)")
        }
    }

    @Test func aMenuThatOpensUpStartsAtItsTriggerAndKeepsHeadersAboveTheirRows() throws {
        func open(_ order: MenuOrder) throws -> [String: CGFloat] {
            let host = host(placed(Menu("Go") {
                Button("First") {}
                Button("Second") {}
                Section("Group") { Button("Third") {}; Button("Fourth") {} }
            }.menuOrder(order), .bottom))
            let trigger = try frame("Go", in: host)
            self.open("Go", on: host)
            #expect(try card(in: host).maxY <= window.height - 8 && card(in: host).minY < trigger.minY)
            return try Dictionary(uniqueKeysWithValues: ["First", "Second", "Group", "Third", "Fourth"].map { ($0, try frame($0, in: host).midY) })
        }
        let up = try open(.priority)
        #expect(up.sorted { $0.value < $1.value }.map(\.key) == ["Group", "Fourth", "Third", "Second", "First"])
        let fixed = try open(.fixed)
        #expect(fixed.sorted { $0.value < $1.value }.map(\.key) == ["First", "Second", "Group", "Third", "Fourth"])
    }

    @Test func desktopMenuOrderAppliesAboveTheTrigger() throws {
        for order in [MenuOrder.priority, .fixed] {
            let host = TestHost(placed(Menu("Go") {
                Button("One") {}
                Button("Two") {}
            }.menuOrder(order), .bottom), size: window, interfaceFamily: .desktop)
            open("Go", on: host)
            let one = try frame("One", in: host), two = try frame("Two", in: host)
            #expect(try max(one.maxY, two.maxY) < frame("Go", in: host).minY)
            #expect((one.midY > two.midY) == (order == .priority))
        }
    }

    @Test func upwardMenuReversesOnlyTheRowsBetweenHeaderAndFooter() throws {
        let host = host(placed(Menu("Go") {
            Section {
                Button("One") {}
                Button("Two") {}
            } header: { Text("Start") } footer: { Text("End") }
            Section("Next") { Button("Three") {} }
        }.menuOrder(.priority), .bottom))
        open("Go", on: host)
        let titles = ["Next", "Three", "Start", "Two", "One", "End"]
        let positions = try titles.map { try frame($0, in: host).midY }
        #expect(positions == positions.sorted())
    }

    @Test func pickerAlignsTheOtherItemsAndSectionTitle() throws {
        let host = host(placed(Menu("Go") {
            Section("Group") {
                Picker("Order", selection: .constant(1)) {
                    Text("One").tag(1)
                    Text("Two").tag(2)
                }
                Button("Reset") {}
            }
        }))
        open("Go", on: host)
        let left = try card(in: host).minX
        for title in ["One", "Two", "Group", "Reset"] {
            #expect(try abs(frame(title, in: host).minX - left - 43.5) < 0.01)
        }
    }

    @Test func toolbarMenuHeadersKeepTheMenuFontAndColor() throws {
        let host = host(NavigationStack {
            Text("Page").navigationTitle("Title").navigationBarTitleDisplayMode(.inline)
                .toolbarTitleMenu { Section("Group") { Button("Save") {} } }
                .toolbarOverflowMenu { Section("Group") { Button("Save") {} } }
                .font(.largeTitle).foregroundStyle(.red)
        })
        for name in ["Title", "More"] {
            let target = try #require(host.allViews.first { $0.accessibility?.label == name && $0.node?.actions.primary != nil })
            target.node?.actions.primary?()
            host.flush()
            host.finishAnimations()
            let header = try #require(host.allViews.last { $0.text == "Group" })
            guard case .text(let text) = header.content else { throw CancellationError() }
            #expect(text.font == Font.footnote.weight(.medium).resolve(in: host.graph._environment))
            #expect(text.color == Color.secondary.resolve(in: host.graph._environment))
            open("Save", on: host)
        }
    }

    @Test func aLongMenuScrollsAndShowsItsFirstRows() throws {
        var picked: [Int] = []
        let host = host(placed(Menu("Long") { ForEach(1..<40) { item in Button("Item \(item)") { picked.append(item) } } }, .bottom))
        open("Long", on: host)
        let card = try card(in: host)
        #expect(card.minY >= 8 && card.maxY <= window.height - 8)
        #expect(try frame("Item 1", in: host).minY < card.minY + 44)
        let scroll = try #require(host.allViews.last { if case .scrollView = $0.content { true } else { false } })
        guard case .scrollView(let content) = scroll.content else { return }
        #expect(abs(content.contentSize.height - 1736) < 0.01)
        // Scrolling must not change the order under the finger.
        scroll.node?.actions.scrolled?(CGPoint(x: 0, y: 800))
        host.flush()
        #expect(try frame("Item 1", in: host).minY < frame("Item 2", in: host).minY)
        open("Item 1", on: host)
        #expect(picked == [1])
    }

    // MARK: Groups

    @Test func oneHairlineSeparatesGroupsAndNoneRows() throws {
        let host = host(placed(Menu("Go") {
            Divider()
            Button("A") {}
            Button("B") {}
            Divider()
            Section("Title") { Button("C") {} }
            Button("Loose") {}
            Divider()
        }))
        open("Go", on: host)
        let lines = hairlines(in: host)
        let card = try card(in: host)
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { abs($0.minX - card.minX - 24) < 0.01 && abs($0.maxX - card.maxX + 24) < 0.01 })
        // Between B and the title, and between the section and the row that is not part of it.
        #expect(try lines[0].minY > frame("B", in: host).maxY && lines[0].maxY < frame("Title", in: host).minY)
        #expect(try lines[1].minY > frame("C", in: host).maxY && lines[1].maxY < frame("Loose", in: host).minY)
        #expect(abs(card.height - 266) < 0.01)
    }

    @Test func aGroupThatComesAndGoesTakesItsHairlineAlong() throws {
        struct Screen: View {
            @State var extra = false
            var body: some View {
                Menu("Go") {
                    Button("Show") { extra.toggle() }.menuActionDismissBehavior(.disabled)
                    if extra { Section { Button("More") {} } }
                }
            }
        }
        let host = host(placed(Screen()))
        open("Go", on: host)
        #expect(hairlines(in: host).isEmpty)
        open("Show", on: host)
        #expect(hairlines(in: host).count == 1 && host.texts.contains("More"))
        open("Show", on: host)
        #expect(hairlines(in: host).isEmpty && !host.texts.contains("More"))
    }

    // MARK: Rows

    @Test func symbolsAndCheckmarksAlignTheTitles() throws {
        let host = host(placed(Menu("Go") {
            Button("Copy", systemImage: "doc.on.doc") {}
            Button("Share", systemImage: "square.and.arrow.up") {}
            Button("Plain") {}
        }))
        open("Go", on: host)
        var card = try card(in: host)
        #expect(try abs(frame("Copy", in: host).minX - card.minX - 64) < 0.01)
        #expect(try abs(frame("Share", in: host).minX - card.minX - 64) < 0.01)
        #expect(try abs(frame("Plain", in: host).minX - card.minX - 28) < 0.01)

        let checked = self.host(placed(Menu("Go") {
            Button("Copy", systemImage: "doc.on.doc") {}
            Toggle("Done", isOn: .constant(true))
            Toggle("Tags", isOn: .constant(false))
        }))
        open("Go", on: checked)
        card = try self.card(in: checked)
        #expect(try abs(frame("Copy", in: checked).minX - card.minX - 79.5) < 0.01)
        #expect(try abs(frame("Done", in: checked).minX - card.minX - 43.5) < 0.01)
        #expect(try abs(frame("Tags", in: checked).minX - card.minX - 43.5) < 0.01)
    }

    @Test func aToggleIsACheckedItemThatClosesTheMenu() throws {
        struct Screen: View {
            @State var on = false
            var body: some View {
                VStack {
                    Text(on ? "state on" : "state off")
                    Menu("Go") { Toggle("Done", isOn: $on) }
                }
            }
        }
        let host = host(placed(Screen()))
        open("Go", on: host)
        func toggle() -> AccessibilityProperties? { host.allViews.compactMap(\.accessibility).first { $0.traits.contains(.isToggle) } }
        #expect(toggle()?.isOn == false)
        open("Done", on: host)
        #expect(host.texts.contains("state on") && !host.texts.contains("Done"))
        open("Go", on: host)
        #expect(toggle()?.isOn == true)
    }

    @Test func destructiveDisabledAndPressedRows() throws {
        var deleted = 0, locked = 0
        let host = host(placed(Menu("Go") {
            Button("Delete", role: .destructive) { deleted += 1 }
            Button("Locked") { locked += 1 }.disabled(true)
            Button("Normal") {}
        }))
        open("Go", on: host)
        let values = EnvironmentValues()
        #expect(try color("Delete", in: host) == Color.red.resolve(in: values))
        #expect(try color("Normal", in: host) != color("Delete", in: host))

        func row(_ title: String) throws -> HeadlessView {
            var view = try #require(host.allViews.last { $0.text == title })
            while view.node?.actions.pressed == nil { view = try #require(view.superview) }
            return view
        }
        func highlights(_ title: String) throws -> [CGRect] {
            try row(title).allDescendants.filter { view in
                if case .shape(let shape) = view.content { return (shape.fill?.opacity ?? 0) > 0 }
                return false
            }.map(\.absoluteFrame)
        }
        #expect(try highlights("Normal").isEmpty)
        try row("Normal").node?.actions.pressed?(true)
        host.flush()
        let highlight = try #require(try highlights("Normal").first)
        let card = try card(in: host)
        #expect(highlight.minX == card.minX + 10 && highlight.maxX == card.maxX - 10 && highlight.height == 44)
        try row("Normal").node?.actions.pressed?(false)
        host.flush()
        #expect(try highlights("Normal").isEmpty)

        try row("Locked").node?.actions.pressed?(true)
        host.flush()
        #expect(try highlights("Locked").isEmpty)
        #expect(try row("Locked").allDescendants.contains { view in
            if case .effect(.opacity(let opacity)) = view.content { return abs(opacity - 0.35) < 0.001 }
            return false
        })
        host.tap("Locked")
        #expect(locked == 0 && host.texts.contains("Locked"))
        host.tap("Delete")
        #expect(deleted == 1)
    }

    @Test func aSecondTextIsASubtitleAndMakesTheRowTaller() throws {
        let host = host(placed(Menu("Go") { Button {} label: { Text("Title"); Text("Detail") } }))
        open("Go", on: host)
        let title = try frame("Title", in: host), detail = try frame("Detail", in: host)
        #expect(detail.minY >= title.maxY && detail.minX == title.minX)
        #expect(try card(in: host).height > 44 + 20)
        #expect(try color("Detail", in: host) != color("Title", in: host))
    }

    @Test func otherContentIsInsetLikeTheRows() throws {
        let host = host(placed(Menu("Go") { Text("Note"); Button("One") {} }))
        open("Go", on: host)
        #expect(try frame("Note", in: host).minX == frame("One", in: host).minX)
        #expect(try card(in: host).height == 2 * 44 + 20)
    }

    @Test func pickerOptionsAreCheckedRowsOnACard() throws {
        struct Screen: View {
            @State var sort = "Date"
            var body: some View {
                Picker("Sort", selection: $sort) { Text("Date").tag("Date"); Text("Name").tag("Name") }.pickerStyle(.menu)
            }
        }
        let host = host(placed(Screen()))
        open("Date", on: host)
        let card = try card(in: host)
        #expect(card.width == 250 && card.height == 2 * 44 + 20)
        #expect(try abs(frame("Name", in: host).minX - card.minX - 43.5) < 0.01)
        open("Name", on: host)
        #expect(host.texts.contains("Name") && !host.texts.contains("Date"))
    }

    // MARK: Submenus

    @Test func aSubmenuOpensOverItsRowAndItsTitleClosesOnlyIt() throws {
        let record = Record()
        let host = host(placed(Menu("Go") {
            Button("Copy") {}
            Menu { Button("Archive") { record.events.append("archive") } } label: { Text("More") } primaryAction: { record.events.append("primary") }
        }))
        open("Go", on: host)
        let row = try frame("More", in: host)
        open("More", on: host)
        #expect(record.events.isEmpty)
        #expect(host.graph.presentations.entries.value.count == 2)
        #expect(try abs(frame("More", in: host).midY - row.midY) < 1)
        #expect(hairlines(in: host).count == 1)
        // The parent's rows fade while the submenu is open.
        func fades() -> Bool {
            host.allViews.contains { view in
                guard case .effect(.opacity(0.5)) = view.content else { return false }
                return view.allDescendants.contains { $0.text == "Copy" }
            }
        }
        #expect(fades())
        let title = try #require(host.allViews.last { $0.text == "More" })
        var target = title
        while target.node?.actions.primary == nil { target = try #require(target.superview) }
        target.node?.actions.primary?()
        host.flush()
        host.finishAnimations()
        #expect(host.graph.presentations.entries.value.count == 1 && !host.texts.contains("Archive") && !fades())
        open("More", on: host)
        open("Archive", on: host)
        #expect(record.events == ["archive"] && host.graph.presentations.entries.value.isEmpty)
    }

    @Test func aSubmenuNearTheBottomKeepsItsTitleFirst() throws {
        let host = host(placed(Menu("Go") { Menu("More") { Button("A") {}; Button("B") {} } }, .bottom))
        open("Go", on: host)
        open("More", on: host)
        let title = try frame("More", in: host), a = try frame("A", in: host), b = try frame("B", in: host)
        #expect(title.midY < min(a.midY, b.midY))
        #expect(try card(in: host).maxY <= window.height - 8)
    }

    // MARK: Context menus

    @Test func aContextMenuLeavesItsSourceVisible() throws {
        for alignment in [Alignment.top, .center, .bottom] {
            let host = host(placed(Text("Row").frame(width: 300, height: 60).contextMenu { Button("Copy") {}; Button("Delete", role: .destructive) {} }, alignment))
            let source = try frame("Row", in: host)
            host.secondaryClick("Row")
            host.finishAnimations()
            let card = try card(in: host)
            #expect(!card.intersects(source), "\(alignment)")
            #expect((card.midY < source.midY) == (alignment == .bottom))
        }
    }

    @Test func aPreviewShowsAboveItsMenu() throws {
        let host = host(placed(Text("Row").contextMenu { Button("Copy") {} } preview: { Text("Preview").frame(width: 140, height: 90) }))
        host.secondaryClick("Row")
        host.finishAnimations()
        #expect(try frame("Preview", in: host).maxY < frame("Copy", in: host).minY)
        #expect(try card(in: host).width == 250)
    }

    // MARK: Appearance

    @Test func theCardFollowsTheColorSchemeAndReducedTransparency() throws {
        func material(_ scheme: ColorScheme, reduced: Bool) throws -> Color.Resolved {
            let host = host(placed(Menu("Go") { Button("One") {} }).environment(\.colorScheme, scheme)
                .environment(\.accessibilityReduceTransparency, reduced))
            open("Go", on: host)
            let card = try card(in: host)
            let fills = host.allViews.compactMap { view -> Color.Resolved? in
                guard case .shape(let shape) = view.content, view.absoluteFrame == card, let fill = shape.fill else { return nil }
                return fill
            }
            return try #require(fills.first { $0.red > 0.05 })
        }
        let light = try material(.light, reduced: false), dark = try material(.dark, reduced: false)
        #expect(light.red > 0.9 && dark.red < 0.3)
        #expect(light.opacity < 1 && dark.opacity < 1)
        #expect(try material(.light, reduced: true).opacity == 1)
        #expect(try material(.dark, reduced: true).opacity == 1)
    }

    @Test func aPopoverPointsAtItsPresenter() throws {
        let anchor = CGRect(x: 100, y: 300, width: 60, height: 20)
        let layout = PhoneAnchoredLayout(anchor: anchor, kind: .popover(hasArrow: true, arrowEdge: .bottom), insets: EdgeInsets())
        let safe = CGRect(x: 8, y: 8, width: 386, height: 858)
        let size = CGSize(width: 200, height: 100)
        let above = CGRect(origin: layout.origin(of: size, in: safe), size: size)
        #expect(above.maxY == anchor.minY - 12)
        let bounds = CGRect(origin: .zero, size: size)
        let down = PhonePopoverShape(anchor: anchor, card: above, radius: 32).path(in: bounds).boundingRect
        #expect(abs(down.maxY - 112) < 2 && down.minY == 0)
        // Too tall for the space above.
        let tall = CGSize(width: 200, height: 320)
        let below = CGRect(origin: layout.origin(of: tall, in: safe), size: tall)
        #expect(below.minY == anchor.maxY + 12)
        let up = PhonePopoverShape(anchor: anchor, card: below, radius: 32).path(in: CGRect(origin: .zero, size: tall)).boundingRect
        #expect(up.minY < -9)
        // A card over its presenter has none.
        let over = PhonePopoverShape(anchor: anchor, card: anchor, radius: 32).path(in: bounds).boundingRect
        #expect(over == bounds)
    }

    @Test func theCardGrowsFromItsTriggerAndFadesWithReducedMotion() throws {
        for reduced in [false, true] {
            let host = host(placed(Menu("Go") { Button("One") {} }, .bottomTrailing))
            host.graph.setEnvironment { $0.accessibilityReduceMotion = reduced }
            host.flush()
            host.tap("Go")
            let layer = try #require(host.allViews.first { $0.presentation.opacity < 1 && $0.allDescendants.contains { $0.text == "One" } })
            #expect(layer.frame.size == window)
            #expect((layer.presentation.scale.width < 1) == !reduced, "\(layer.presentation)")
            if !reduced { #expect(layer.presentation.anchor.x > 0.9 && layer.presentation.anchor.y > 0.9) }
            host.finishAnimations()
            #expect(layer.presentation.opacity == 1 && layer.presentation.scale == CGSize(width: 1, height: 1))
        }
    }

    @Test func toolbarTitleMenuPreservesPresentationMenuEnvironment() throws {
        var captured = EnvironmentValues()
        captured.toggleStyle = .button
        captured.menuIsBorderless = true
        captured.phoneMenuHasCheckmarks = false
        captured.labelColors = .macOS
        var seenToggleStyle: ToggleStyleKind?
        var seenCustomToggleStyle = false
        var seenMenuStyle = false
        var seenBorderless: Bool?
        var seenCheckmarks: Bool?
        var seenLabelColors: LabelColors?
        struct Probe: View {
            let record: (EnvironmentValues) -> Void
            @Environment(\.self) private var env
            var body: some View {
                let _ = record(env)
                Text("Item")
            }
        }
        let item = ToolbarMenuContent(content: AnyView(Probe { env in
            seenToggleStyle = env.toggleStyle
            seenCustomToggleStyle = env.customToggleStyle != nil
            seenMenuStyle = env[style: MenuStyleConfiguration.self] != nil
            seenBorderless = env.menuIsBorderless
            seenCheckmarks = env.phoneMenuHasCheckmarks
            seenLabelColors = env.labelColors
        }), environment: captured)
        let host = host(
            ToolbarCapturedMenuItems(item: item)
                .toggleStyle(PhoneMenuTestToggleStyle())
                .menuStyle(PhoneMenuTestMenuStyle())
                .environment(\.labelColors, .iOS)
                .environment(\.phoneMenuHasCheckmarks, true)
        )
        host.flush()
        #expect(seenToggleStyle == .automatic)
        #expect(seenCustomToggleStyle)
        #expect(seenMenuStyle)
        #expect(seenBorderless == false)
        #expect(seenCheckmarks == true)
        #expect(seenLabelColors == .iOS)
    }

    @Test func verticalPopoverEdgesChooseOppositeSidesOfTheSameAnchor() throws {
        struct Item: Identifiable { let id = 1 }
        let below = host(placed(Text("Source").popover(isPresented: .constant(true), arrowEdge: .top) { Text("Tip") }))
        let above = host(placed(Text("Source").popover(item: .constant(Item()), arrowEdge: .bottom) { _ in Text("Tip") }))
        below.finishAnimations()
        above.finishAnimations()
        #expect(try frame("Tip", in: below).minY > frame("Source", in: below).maxY)
        #expect(try frame("Tip", in: above).maxY < frame("Source", in: above).minY)
        for host in [below, above] {
            #expect(!host.backend.unsupported.contains { $0.hasPrefix("popover") })
        }
    }

    @Test func popoverReportsPointAndCustomRectAttachments() {
        struct Item: Identifiable { let id = 1 }
        let point = host(Text("Source").popover(isPresented: .constant(false), attachmentAnchor: .point(.center)) { Text("Tip") })
        let rect = host(Text("Source").popover(item: .constant(nil as Item?), attachmentAnchor: .rect(.rect(.zero)),
                                               arrowEdge: .trailing) { _ in Text("Tip") })
        #expect(point.backend.unsupported.contains("popover attachmentAnchor"))
        #expect(rect.backend.unsupported.contains("popover attachmentAnchor"))
        #expect(rect.backend.unsupported.contains("popover arrowEdge"))
    }

    @Test func popoverReportsNonDefaultArrowEdge() {
        let host = host(Text("Source").popover(isPresented: .constant(false), arrowEdge: .leading) { Text("Tip") })
        host.flush()
        #expect(host.backend.unsupported.contains("popover arrowEdge"))
    }
}

private struct PhoneMenuTestToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

private struct PhoneMenuTestMenuStyle: MenuStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
