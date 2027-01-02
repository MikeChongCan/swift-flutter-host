import Foundation
import Testing
@testable import FlutterBackend
import _SwiftUICore
#if canImport(CoreText)
import CoreText
#endif

private struct MenuPage: View {
    var dark = false
    var reduced = false
    var row = false
    @State private var done = true
    @State private var tags = false
    @State private var shown = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [.orange, .blue], startPoint: .leading, endPoint: .trailing)
            VStack(spacing: 40) {
                if row {
                    Text("Row").frame(width: 300, height: 60).contextMenu { items }
                    Button("Info") { shown = true }.popover(isPresented: $shown) { Text("Popover content").padding() }
                } else {
                    Menu("Actions") { items }
                }
                Spacer()
            }
            .padding(.top, 60)
        }
        .environment(\.colorScheme, dark ? .dark : .light)
        .environment(\.accessibilityReduceTransparency, reduced)
    }

    @ViewBuilder private var items: some View {
        Button("Copy", systemImage: "doc.on.doc") {}
        Button("Share", systemImage: "square.and.arrow.up") {}
        Button("Unavailable", systemImage: "lock") {}.disabled(true)
        Divider()
        Toggle("Show Done", isOn: $done)
        Toggle("Show Tags", isOn: $tags)
        Menu("More", systemImage: "ellipsis") { Button("Archive") {}; Button("Pin") {} }
        Section("Danger") { Button("Delete", systemImage: "trash", role: .destructive) {} }
    }
}

extension SessionTests {
    /// A session at the size of a phone, and its batches so far.
    @MainActor private final class Phone {
        let session: Session
        private(set) var bytes: [UInt8] = []
        private var time = 100.0

        init(_ view: some View) {
            let text = FixedText()
            text.metrics = Self.measure
            session = Session(id: 7, measurer: text, images: [:], size: CGSize(width: 402, height: 874), pixelRatio: 2, time: time, phase: .active) {
                ViewGraph(rootView: view, backend: $0)
            }
        }

        /// The size that the font of the Flutter package gives. Its advances are those of the system font.
        private static func measure(_ text: [UInt8]) -> TextSize {
            func value<T>(_ type: T.Type, _ at: Int) -> T { text.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: T.self) } }
            let size = CGFloat(value(Float.self, 0)), length = Int(value(Int32.self, 26))
            let string = String(decoding: text[30..<30 + length], as: UTF8.self)
            let height = (size * 1.193 * 3).rounded() / 3
            var width = CGFloat(string.count) * size * 0.55
            #if canImport(CoreText)
            if let font = CTFontCreateUIFontForLanguage(.system, size, nil) {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
                width = CTLineGetTypographicBounds(line, nil, nil, nil).rounded(.up) + 1
            }
            #endif
            return TextSize(width: width, height: height, firstBaseline: size * 0.95, lineHeight: height)
        }

        @discardableResult func step(_ seconds: Double = 1) -> Batch {
            time += seconds
            session.frame(time: time, size: CGSize(width: 402, height: 874), pixelRatio: 2)
            session.observeField()
            let batch = session.takeBatch() ?? []
            bytes += batch
            return Batch(batch)
        }

        /// The batches for `flutter/test/menu_appearance_test.dart`: MENU_TRACE=flutter/test/fixtures, then run these tests.
        func trace(_ name: String) throws {
            guard let directory = ProcessInfo.processInfo.environment["MENU_TRACE"] else { return }
            try Data(bytes).write(to: URL(fileURLWithPath: directory).appendingPathComponent("menu_\(name).bin"))
        }
    }

    @Test(arguments: [(false, false), (true, false), (false, true), (true, true)])
    func aMenuIsMaterialWithShadowsAroundIt(dark: Bool, reduced: Bool) throws {
        let phone = Phone(MenuPage(dark: dark, reduced: reduced))
        defer { phone.session.tearDown() }
        let page = phone.step()
        #expect(page.reports.isEmpty)
        phone.session.handle(.primary, node: try #require(page.buttons.first), a: 0)
        let opening = phone.step(0.02)
        // It grows from its trigger as one layer.
        #expect(opening.presentationScale.values.contains { $0 > 0.1 && $0 < 0.9 })
        #expect(opening.reports.isEmpty)
        let surface = try #require(opening.glassSurfaces.first)
        #expect(opening.glassSurfaces.count == 1)
        #expect(surface.variant == 0x82)
        #expect((surface.flags & 8 != 0) == dark && (surface.flags & 16 != 0) == reduced)
        #expect(opening.kinds.values.filter { $0 == .shadow || $0 == .shadowedShape }.count == 2)
        #expect(Set(["Copy", "Show Done", "More", "Danger", "Delete"]).isSubset(of: Set(opening.texts.values)))
        let settled = phone.step()
        #expect(settled.reports.isEmpty)
        try phone.trace((dark ? "dark" : "light") + (reduced ? "_reduced" : ""))
    }

    @Test func aPressedRowIsHighlightedAndASubmenuOpensOverItsRow() throws {
        let phone = Phone(MenuPage())
        defer { phone.session.tearDown() }
        phone.session.handle(.primary, node: try #require(phone.step().buttons.first), a: 0)
        phone.step(0.02)
        phone.step()
        let all = Batch(phone.bytes)
        func control(_ title: String) throws -> Int32 {
            var id = try #require(all.texts.first { $0.value == title }?.key)
            while !all.buttons.contains(id) { id = try #require(all.children.first { $0.value.contains(id) }?.key) }
            return id
        }
        let share = try control("Share")
        phone.session.handle(.pressed, node: share, a: 1)
        let pressed = phone.step()
        #expect(pressed.shapes.contains { $0.fill == 0x1C00_0000 && $0.size.height == 44 })
        try phone.trace("pressed")
        phone.session.handle(.pressed, node: share, a: 0)
        phone.step()
        phone.session.handle(.primary, node: try control("More"), a: 0)
        let opening = phone.step(0.02)
        #expect(opening.reports.isEmpty && opening.texts.values.contains("Archive"))
        phone.step()
        try phone.trace("submenu")
    }

    @Test func aContextMenuAndAPopoverReportNothing() throws {
        let phone = Phone(MenuPage(row: true))
        defer { phone.session.tearDown() }
        let page = phone.step()
        let menu = try #require(page.spoken.first { $0.value.actions == ["showMenu "] }?.key)
        phone.session.handle(.accessibilityAction, node: menu, a: 0)
        let opened = phone.step(0.02)
        #expect(opened.reports.isEmpty && opened.texts.values.contains("Delete"))
        phone.step()
        try phone.trace("context")

        let second = Phone(MenuPage(row: true))
        defer { second.session.tearDown() }
        second.session.handle(.primary, node: try #require(second.step().buttons.first), a: 0)
        let popover = second.step(0.02)
        #expect(popover.reports.isEmpty && popover.texts.values.contains("Popover content"))
        #expect(popover.glassSurfaces.count == 1)
        second.step()
        try second.trace("popover")
    }
}
