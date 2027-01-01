import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless

@MainActor
@Suite(.serialized)
struct PhoneSheetTests {
    private let scale: CGFloat = 386 / 402
    private let safe = EdgeInsets(top: 62, bottom: 34)

    private struct Quarter: CustomPresentationDetent {
        static func height(in context: Context) -> CGFloat? {
            context.colorScheme == .dark ? nil : context.maxDetentValue / 4
        }
    }

    private struct Detents: View {
        @State var open = true
        @State var selected = PresentationDetent.height(180)
        @State var locked = false

        var body: some View {
            Button("Open") { open = true }
                .sheet(isPresented: $open) {
                    VStack {
                        Button("Quarter") { selected = .custom(Quarter.self) }
                        Button("Half") { selected = .fraction(0.5) }
                        Button("Lock") { locked.toggle() }
                        Text(selected == .large ? "Full" : "Partial")
                    }
                    .presentationDetents([.custom(Quarter.self), .height(180), .fraction(0.5), .large], selection: $selected)
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.5)))
                    .interactiveDismissDisabled(locked)
                }
        }
    }

    @Test(arguments: [PresentationDetent.medium, .large])
    func openingTracksTheCardWithoutFadingItsContents(detent: PresentationDetent) throws {
        let host = TestHost(size: CGSize(width: 402, height: 874), interfaceFamily: .phone) { backend in
            ViewGraph(rootView: Text("Page").sheet(isPresented: .constant(true)) {
                Text("Content").presentationDetents([detent])
            }, backend: backend)
        }
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        // A missed frame while mounting must not skip the first part of the spring.
        host.advance(by: 0.15)
        let distance = detent == .medium ? 874 * 0.56 : 874
        // Remaining travel measured at 60 Hz on iOS, relative to the unscaled height.
        var previous = 1
        for (frame, fraction) in [(1, 0.963), (4, 0.657), (10, 0.193), (18, 0.027), (30, 0.001)] {
            if frame > previous { host.advance(by: Double(frame - previous) / 60) }
            previous = frame
            #expect(abs(sheet.presentation.offset.height / distance - fraction) < 0.005)
            #expect(sequence(first: sheet, next: { $0.superview }).allSatisfy { $0.presentation.opacity == 1 })
        }
        host.advance(by: 1.0 / 60)
        #expect(sheet.presentation.isIdentity)
    }

    fileprivate struct Record: Identifiable { let id: String }

    @Observable fileprivate final class Selection {
        var item: Record? = Record(id: "Original")
        var dismissals = 0
    }

    private struct CloseButton: View {
        @Environment(\.dismiss) private var dismiss
        var body: some View { Button("Close") { dismiss() } }
    }

    private struct Editor: View {
        @Bindable var selection: Selection
        let detent: PresentationDetent
        var body: some View {
            Text("Page").sheet(item: $selection.item, onDismiss: { selection.dismissals += 1 }) { record in
                VStack { Text(record.id); CloseButton() }.presentationDetents([detent])
            }
        }
    }

    @Test(arguments: [PresentationDetent.medium, .large], [false, true])
    func dismissalKeepsTheItemAndSlidesItsOpaqueCard(detent: PresentationDetent, byButton: Bool) throws {
        let selection = Selection()
        let host = phone(Editor(selection: selection, detent: detent))
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let content = try #require(host.view(withText: "Original"))
        if byButton { host.tap("Close") } else { selection.item = nil; host.flush() }
        #expect(selection.item == nil)
        #expect(!host.graph.canGoBack)
        let distance = detent == .medium ? sheet.frame.height / scale : sheet.frame.height
        // As on iOS the card travels its unscaled height. Even a slow first
        // frame starts with the first sample of the spring.
        host.advance(by: 0.15)
        var previous = 1
        for (frame, fraction) in [(1, 0.038), (4, 0.344), (10, 0.807), (18, 0.973), (30, 0.999)] {
            if frame > previous { host.advance(by: Double(frame - previous) / 60) }
            previous = frame
            #expect(host.view(withText: "Original") === content)
            #expect(abs(sheet.presentation.offset.height / distance - fraction) < 0.005)
            #expect(sequence(first: content, next: { $0.superview }).allSatisfy { $0.presentation.opacity == 1 })
            #expect(selection.dismissals == 0)
        }
        host.advance(by: 1.0 / 60)
        #expect(host.view(withText: "Original") == nil)
        #expect(selection.dismissals == 1)
    }

    @Test func reopeningAnItemSheetSeedsFreshStateAfterDismissal() {
        struct Item: Identifiable {
            let id = 1
            let title: String
        }
        struct Draft: View {
            @State var title: String
            @Environment(\.dismiss) private var dismiss

            init(_ item: Item) { _title = State(initialValue: item.title) }

            var body: some View {
                VStack {
                    Text(title)
                    Button("Edit") { title = "Edited" }
                    Button("Close") { dismiss() }
                }
            }
        }
        struct Page: View {
            @State private var item: Item?

            var body: some View {
                VStack {
                    Button("Open") { item = Item(title: "Original") }
                    Button("Reopen") { item = Item(title: "Saved") }
                }
                .sheet(item: $item) { Draft($0) }
            }
        }
        let host = phone(Page())
        host.tap("Open")
        host.finishAnimations()
        #expect(host.texts.contains("Original"))
        host.tap("Edit")
        host.tap("Close")
        host.advance(by: 0.15)
        #expect(host.texts.contains("Edited"))
        host.finishAnimations()
        #expect(!host.texts.contains("Edited"))
        host.tap("Reopen")
        host.finishAnimations()
        #expect(host.texts.contains("Saved"))
    }

    @Test(arguments: [PresentationDetent.medium, .large])
    func releasedCardContinuesFromItsDraggedPosition(detent: PresentationDetent) throws {
        let selection = Selection()
        let host = phone(Editor(selection: selection, detent: detent))
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let drag = try #require(sheet.node?.actions.sheetDrag)
        let distance = detent == .medium ? sheet.frame.height / scale : sheet.frame.height
        let pull = sheet.frame.height * 0.65
        drag.handle(.began, translation: 0, velocity: 0)
        drag.handle(.moved, translation: pull, velocity: 0)
        host.flush()
        let released = sheet.absoluteFrame.minY
        drag.handle(.ended, translation: pull, velocity: 0)
        host.flush()
        #expect(sheet.absoluteFrame.minY + sheet.presentation.offset.height == released)
        host.advance(by: 1.0 / 60)
        #expect(sheet.absoluteFrame.minY + sheet.presentation.offset.height > released)
        host.advance(by: 9.0 / 60)
        // The release spring covers only the remaining distance at either detent.
        #expect(abs(sheet.presentation.offset.height / (distance - pull) - 0.807) < 0.005)
        #expect(host.view(withText: "Original") != nil)
        host.finishAnimations()
        #expect(host.view(withText: "Original") == nil)
        #expect(selection.dismissals == 1)
    }

    @Test(arguments: [PresentationDetent.medium, .large])
    func earlyDismissalAndReopeningEachWaitForTheirTurn(detent: PresentationDetent) throws {
        let selection = Selection()
        let host = phone(Editor(selection: selection, detent: detent))
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        for _ in 0..<11 { host.advance(by: 1.0 / 60) }
        let interrupted = sheet.presentation.offset.height
        selection.item = nil
        host.flush()
        host.advance(by: 1.0 / 60)
        #expect(sheet.presentation.offset.height < interrupted)
        for _ in 0..<19 { host.advance(by: 1.0 / 60) }
        #expect(sheet.presentation.isIdentity)
        for _ in 0..<5 { host.advance(by: 1.0 / 60) }
        let closing = sheet.presentation.offset.height
        #expect(closing > 0)
        selection.item = Record(id: "Replacement")
        host.flush()
        #expect(sheet.presentation.offset.height == closing)
        for _ in 0..<25 {
            host.advance(by: 1.0 / 60)
            #expect(sheet.presentation.offset.height > closing)
            #expect(host.view(withText: "Original") != nil)
            #expect(host.view(withText: "Replacement") == nil)
        }
        host.advance(by: 1.0 / 60)
        let distance = detent == .medium ? sheet.frame.height / scale : sheet.frame.height
        #expect(abs(sheet.presentation.offset.height - distance) < 0.01)
        host.advance(by: 1.0 / 60)
        #expect(sheet.presentation.offset.height < distance)
        host.finishAnimations()
        #expect(host.views(withText: "Replacement").count == 1)
        #expect(host.view(withText: "Original") == nil)
        #expect(sheet.presentation.isIdentity)
        #expect(selection.dismissals == 0)
        #expect(host.graph.canGoBack)
    }

    @Test func detentsUseLayoutHeightBeforeScaling() throws {
        for (width, height, top, bottom) in [(402, 874, 62, 34), (390, 844, 47, 34), (375, 667, 20, 0)] {
            let available = CGFloat(height - top - bottom)
            let ratio = CGFloat(width - 16) / CGFloat(width)
            for (detent, content) in [(PresentationDetent.height(220), CGFloat(220)),
                                      (.medium, available * 0.56), (.fraction(0.5), available / 2),
                                      (.fraction(0.9), available * 0.9)] {
                let host = TestHost(size: CGSize(width: width, height: height), interfaceFamily: .phone) { backend in
                    let graph = ViewGraph(rootView: Text("Page").sheet(isPresented: .constant(true)) {
                        Color.red.frame(width: 200, height: 10).presentationDetents([detent, .large])
                    }, backend: backend)
                    graph.setSafeAreaInsets(container: EdgeInsets(top: CGFloat(top), bottom: CGFloat(bottom)), keyboard: EdgeInsets())
                    return graph
                }
                host.finishAnimations()
                let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
                #expect(sheet.node?.actions.sheetDrag?.glassRadius != nil)
                #expect(abs(sheet.absoluteFrame.maxY - CGFloat(height - 8)) < 0.001)
                #expect(abs(sheet.frame.height - (content + CGFloat(bottom)) * ratio) < 0.001)
                #expect(abs(sheet.frame.width - CGFloat(width - 16)) < 0.001)
                let marker = try #require(sheet.allDescendants.first { $0.frame.size == CGSize(width: 200, height: 10) })
                #expect(abs(marker.absoluteFrame.midY - (CGFloat(height - 8 - bottom) - content / 2)) < 0.001)
            }
        }
    }

    @Test func floatingCornersRespectDisplayAndExplicitOverride() throws {
        for (display, expected): (CGFloat?, CGFloat) in [(nil, 40), (0, 22), (48, 40), (64, 56)] {
            let host = phone(Text("Page").sheet(isPresented: .constant(true)) {
                Text("Content").presentationDetents([.medium, .large])
            })
            host.graph.setEnvironment { $0.phoneDisplayCornerRadius = display }
            host.flush()
            host.finishAnimations()
            let actions = host.allViews.compactMap { $0.node?.actions.sheetDrag }
            let drag = try #require(actions.first)
            #expect(drag.glassRadius == 40 * scale)
            #expect(drag.glassBottomRadius == expected * scale)
        }
        let host = phone(Text("Page").sheet(isPresented: .constant(true)) {
            Text("Content").presentationDetents([.medium, .large]).presentationCornerRadius(16)
        })
        host.finishAnimations()
        let actions = host.allViews.compactMap { $0.node?.actions.sheetDrag }
        let drag = try #require(actions.first)
        #expect(drag.glassRadius == 16 * scale)
        #expect(drag.glassBottomRadius == 16 * scale)
    }

    @Test func glassSwitchesBeforeTheEndOfTheDrag() throws {
        let host = phone(Text("Page").sheet(isPresented: .constant(true)) {
            Text("Content").presentationDetents([.medium, .large])
        })
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let drag = try #require(sheet.node?.actions.sheetDrag)
        let start = sheet.absoluteFrame.minY
        let material = Color.rgb(1, 1, 1, 0.52)
        let grabber = Color.rgb(0, 0, 0.04, 0.27)
        func fills() -> [Color.Resolved] {
            sheet.allDescendants.compactMap {
                if case .shape(let shape) = $0.content { return shape.fill }
                return nil
            }
        }
        #expect(fills().contains(material))
        #expect(fills().contains(grabber))
        let rim = sheet.allDescendants.compactMap { view -> CGFloat? in
            guard case .shape(let shape) = view.content, shape.gradient != nil else { return nil }
            return shape.lineWidth
        }
        #expect(rim.sorted() == [PhoneMetrics.Bar.hairline, 2 * PhoneMetrics.Bar.hairline])
        drag.handle(.began, translation: 0, velocity: 0)
        for distance: CGFloat in [160, 200, 120] {
            drag.handle(.moved, translation: -distance, velocity: 0)
            host.flush()
            #expect(abs(sheet.absoluteFrame.minY - (start - distance)) < 0.001)
            #expect(sheet.frame.width > 386 && sheet.frame.width < 402)
            #expect((sheet.node?.actions.sheetDrag?.glassRadius != nil) == (distance < 180))
            #expect(fills().contains(material) == (distance < 180))
        }
    }

    @Test func sheetSelectionDragAndModalOrder() throws {
        let host = phone(Detents())
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let drag = try #require(sheet.node?.actions.sheetDrag)
        #expect(abs(sheet.absoluteFrame.height - (180 + safe.bottom) * scale) < 0.001)
        #expect(!host.allViews.contains { $0.accessibility?.traits.contains(.isModal) == true })
        let group = try #require(host.allViews.first { $0.accessibility?.label == "Sheet" })
        #expect(group.absoluteFrame == sheet.absoluteFrame)
        host.tap("Quarter")
        host.finishAnimations()
        #expect(abs(sheet.absoluteFrame.height - ((874 - safe.top - safe.bottom) / 4 + safe.bottom) * scale) < 0.001)
        host.tap("Half")
        host.finishAnimations()
        #expect(abs(sheet.absoluteFrame.height - ((874 - safe.top - safe.bottom) / 2 + safe.bottom) * scale) < 0.001)
        let beforeDrag = sheet.absoluteFrame.minY
        drag.handle(.began, translation: 0, velocity: 0)
        drag.handle(.moved, translation: -60, velocity: 0)
        host.flush()
        #expect(abs(sheet.absoluteFrame.minY - (beforeDrag - 60)) < 0.001)
        drag.handle(.ended, translation: -300, velocity: 0)
        host.flush()
        host.finishAnimations()
        #expect(host.texts.contains("Full"))
        #expect(sheet.absoluteFrame.minY == safe.top)
        #expect(host.allViews.contains { $0.accessibility?.traits.contains(.isModal) == true })
        host.tap("Lock")
        drag.handle(.began, translation: 0, velocity: 0)
        drag.handle(.ended, translation: 850, velocity: 0)
        host.flush()
        host.finishAnimations()
        #expect(host.graph.canGoBack)
        #expect(host.texts.contains("Partial"))
        #expect(host.graph.handleBack())
        host.flush()
        #expect(host.graph.canGoBack)
        host.tap("Lock")
        #expect(host.graph.handleBack())
        host.flush()
        #expect(!host.graph.canGoBack)
    }

    @Test func groupedListInSheetStartsBelowGrabberAndExpandsFirst() throws {
        let host = phone(Text("Page").sheet(isPresented: .constant(true)) {
            List { ForEach(0..<40) { index in Text("Row \(index)") } }
                .presentationDetents([.medium, .large])
        })
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let scroll = try #require(sheet.allDescendants.first {
            if case .scrollView = $0.content { return true }
            return false
        })
        let first = try #require(scroll.allDescendants.first {
            if case .effect(.clip) = $0.content { return $0.frame.height >= 44 }
            return false
        })
        // Headless frames omit transforms. Compare the two layout-space origins.
        let gap = first.absoluteFrame.minY - scroll.absoluteFrame.minY
        #expect(abs(gap - 35) < 0.001)
        let drag = try #require(sheet.node?.actions.sheetDrag)
        #expect(abs(drag.expansion - (812 - 8 - (778 * 0.56 + 34) * scale)) < 0.001)
        drag.handle(.began, translation: 0, velocity: 0)
        drag.handle(.moved, translation: -250, velocity: 0)
        host.flush()
        #expect(sheet.absoluteFrame.height > 600)
        drag.handle(.ended, translation: -250, velocity: 0)
        host.flush()
        host.finishAnimations()
        #expect(sheet.absoluteFrame.minY == safe.top)
        #expect(sheet.node?.actions.sheetDrag?.expansion == 0)
    }

    @Test(arguments: [false, true])
    func groupedListKeepsItsCardUnderVisibleRowsWhileSheetSettles(bound: Bool) throws {
        struct Screen: View {
            let bound: Bool
            @State private var selected = PresentationDetent.medium

            var body: some View {
                Text("Page").sheet(isPresented: .constant(true)) {
                    if bound { rows.presentationDetents([.medium, .large], selection: $selected) }
                    else { rows.presentationDetents([.medium, .large]) }
                }
            }

            private var rows: some View {
                List {
                    ForEach(0..<40) { index in Text("Row \(index)").frame(height: 52) }
                }
                .listStyle(.insetGrouped)
            }
        }
        let host = phone(Screen(bound: bound))
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let scroll = try #require(sheet.allDescendants.first {
            if case .scrollView = $0.content { return true }
            return false
        })
        let mediumHeight = scroll.frame.height
        let drag = try #require(sheet.node?.actions.sheetDrag)
        if bound {
            drag.handle(.began, translation: 0, velocity: 0)
            drag.handle(.moved, translation: -300, velocity: 0)
            host.flush()
            drag.handle(.ended, translation: -300, velocity: 0)
            host.flush()
            host.finishAnimations()
            try #require(sheet.absoluteFrame.minY == safe.top)
        }
        let translation: CGFloat = bound ? 210 : -160
        drag.handle(.began, translation: 0, velocity: 0)
        drag.handle(.moved, translation: translation, velocity: 0)
        host.flush()
        let draggedHeight = scroll.frame.height
        func cellContaining(_ row: HeadlessView) -> HeadlessView? {
            sequence(first: row, next: { $0.superview }).first {
                if case .effect(.clip) = $0.content { return true }
                return false
            }
        }
        let draggedRows = try scroll.allDescendants.compactMap { row -> (label: String, top: CGFloat, bottom: CGFloat)? in
            guard let label = row.text else { return nil }
            let frame = try #require(cellContaining(row)).absoluteFrame.offsetBy(dx: 0, dy: -scroll.absoluteFrame.minY)
            return frame.minY < draggedHeight ? (label, frame.minY, frame.maxY) : nil
        }
        try #require(draggedRows.contains { $0.top > mediumHeight })

        drag.handle(.ended, translation: translation, velocity: 0)
        host.flush()
        var sawSettlingFrame = false
        var sawPartiallyVisibleRow = false
        for frame in 0...14 {
            let height = scroll.frame.height
            let settling = mediumHeight + 1 < height && height < draggedHeight - 1
            sawSettlingFrame = sawSettlingFrame || settling
            let drawnRows = scroll.allDescendants
            for (label, top, bottom) in draggedRows where top < height - 0.001 {
                sawPartiallyVisibleRow = sawPartiallyVisibleRow || (settling && bottom > height)
                let row = try #require(drawnRows.first { $0.text == label }, "\(label) is visible in frame \(frame)")
                let cell = try #require(cellContaining(row))
                let card = try #require(cell.allDescendants.first {
                    if case .color = $0.content { return $0.absoluteFrame == cell.absoluteFrame }
                    return false
                })
                let branch = sequence(first: card, next: { $0.superview }).prefix { $0 !== scroll }
                #expect(branch.allSatisfy { $0.presentation.opacity == 1 }, "\(label) fades in frame \(frame)")
                let radius = label == "Row 0" ? PhoneMetrics.groupRadius : 0
                let shape = UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius)
                #expect(cell.content == .effect(.clip(shape.path(in: CGRect(origin: .zero, size: cell.frame.size)))),
                        "\(label) has a card corner inside the section in frame \(frame)")
            }
            host.advance(by: 1.0 / 60)
        }
        #expect(sawSettlingFrame)
        #expect(sawPartiallyVisibleRow)
        #expect(abs(scroll.frame.height - mediumHeight) < 0.001)
    }

    @Test func keyboardExpandedSheetUsesCurrentInsetsAndDragStart() throws {
        struct Screen: View {
            @State var open = true
            var body: some View {
                Text("Root").sheet(isPresented: $open) {
                    Text("Body").presentationDetents([.medium])
                }
            }
        }
        let host = phone(Screen())
        let keyboard = EdgeInsets(bottom: 328)
        host.graph.setSafeAreaInsets(container: safe, keyboard: keyboard)
        host.flush()
        host.finishAnimations()
        let entry = try #require(host.graph.presentations.top)
        func chrome(_ bottom: CGFloat) -> _PresentationChrome {
            _PresentationChrome(entry: entry, family: .phone, insets: keyboard, bottomInset: bottom, anchor: nil)
        }
        #expect(!_PresentationChrome._isIdentical(chrome(safe.bottom), chrome(0)))
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        #expect(sheet.absoluteFrame.height == 874 - safe.top)
        host.graph.setSafeAreaInsets(container: EdgeInsets(top: safe.top, bottom: 0), keyboard: keyboard)
        host.flush()
        host.finishAnimations()
        #expect(sheet.absoluteFrame.height == 874 - safe.top)
        let drag = try #require(sheet.node?.actions.sheetDrag)
        drag.handle(.began, translation: 0, velocity: 0)
        drag.handle(.moved, translation: 250, velocity: 0)
        host.flush()
        drag.handle(.ended, translation: 250, velocity: 0)
        host.flush()
        host.finishAnimations()
        #expect(host.graph.canGoBack)
    }

    @Test func keysStayInsideModalAndInteractiveChild() throws {
        let host = phone(Button("Root") {}.keyboardShortcut("r")
            .sheet(isPresented: .constant(true)) {
                Button("Parent") {}.keyboardShortcut("p")
                    .sheet(isPresented: .constant(true)) {
                        VStack {
                            Text("Child").focusable().onKeyPress("a") { .handled }
                            Button("Shortcut") {}.keyboardShortcut("c")
                        }
                            .presentationDetents([.medium])
                            .presentationBackgroundInteraction(.enabled)
                    }
            })
        host.finishAnimations()
        let focus = try #require(host.allViews.first {
            if case .effect(.focusable) = $0.content { return true }
            return false
        }?.node)
        let key = KeyPress(key: "a", characters: "a", modifiers: [], phase: .down)
        #expect(host.graph.handleHardwareKey(key, focused: focus))
        #expect(!host.graph.handleHardwareKey(KeyPress(key: "r", characters: "r", modifiers: .command, phase: .down), focused: nil))
        #expect(host.graph.handleHardwareKey(KeyPress(key: "c", characters: "c", modifiers: .command, phase: .down), focused: nil))
        #expect(!host.graph.handleHardwareKey(KeyPress(key: "p", characters: "p", modifiers: .command, phase: .down), focused: nil))
    }

    @Test func hiddenModalDoesNotCaptureShortcuts() {
        let host = phone(VStack {
            Button("Visible") {}.keyboardShortcut("v")
            Text("Hidden").accessibilityAddTraits(.isModal).accessibilityHidden(true)
        })
        let key = KeyPress(key: "v", characters: "v", modifiers: .command, phase: .down)
        #expect(host.graph.handleHardwareKey(key, focused: nil))
    }

    @Test func gestureDoesNotCombineFormControls() throws {
        let host = phone(VStack {
            TextField("Name", text: .constant(""))
            ScrollView { Button("Submit") {} }
        }.gesture(TapGesture()))
        let gesture = try #require(host.allViews.first { $0.accessibility?.actions.contains { $0.kind == .standard(.default) } == true })
        #expect(gesture.accessibility?.children != .combine)
    }

    @Test func keyboardExpandsMediumAndKeepsTheCustomBackground() throws {
        struct Screen: View {
            @State var open = true
            @State var detent = PresentationDetent.medium
            var body: some View {
                Text("Root").sheet(isPresented: $open) {
                    NavigationStack { Text(detent == .large ? "Large" : "Medium") }
                        .presentationDetents([.medium, .large], selection: $detent)
                        .presentationBackground { Color.red }
                        .presentationDragIndicator(.hidden)
                }
            }
        }
        let host = phone(Screen())
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        #expect(abs(sheet.absoluteFrame.height - (778 * 0.56 + safe.bottom) * scale) < 0.001)
        let background = try #require(sheet.allDescendants.first { $0.content == .color(Color.red.resolve(in: EnvironmentValues())) })
        #expect(background.frame.width == 402)
        #expect(abs(background.frame.height * scale - sheet.frame.height) < 0.001)
        #expect(sheet.node?.actions.sheetDrag?.glassRadius == nil)
        #expect(!sheet.allDescendants.contains { $0.frame.size == CGSize(width: 60, height: 4) })
        host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets(bottom: 328))
        host.flush()
        host.finishAnimations()
        #expect(sheet.absoluteFrame.minY == safe.top)
        #expect(host.texts.contains("Large"))
        #expect(host.view(withText: "Large")?.absoluteFrame.maxY ?? 874 <= 546)
    }

    @Test func spokenAdjustmentsChangeAnUnboundSheet() throws {
        struct Screen: View {
            @State var open = true
            var body: some View {
                Text("Root").sheet(isPresented: $open) {
                    Text("Sheet").presentationDetents([.large, .medium])
                }
            }
        }
        let host = phone(Screen())
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { $0.node?.actions.sheetDrag != nil })
        let modal = try #require(host.allViews.first { $0.accessibility?.traits.contains(.isModal) == true })
        let adjust = try #require(modal.accessibility?.actions.first { $0.kind == .adjust(.increment) })
        #expect(modal.accessibility?.label == "Sheet")
        #expect(modal.accessibility?.value == "1 of 2")
        #expect(sheet.absoluteFrame.minY > safe.top)
        #expect(sheet.allDescendants.contains { $0.frame.size == CGSize(width: 60, height: 4) })
        adjust.perform()
        host.flush()
        host.finishAnimations()
        #expect(sheet.absoluteFrame.minY == safe.top)
        #expect(modal.accessibility?.value == "2 of 2")
        let lower = try #require(modal.accessibility?.actions.first { $0.kind == .adjust(.decrement) })
        lower.perform()
        host.flush()
        host.finishAnimations()
        #expect(sheet.absoluteFrame.minY > safe.top)
        #expect(host.graph.canGoBack)
    }

    private func phone<V: View>(_ view: V) -> TestHost {
        TestHost(size: CGSize(width: 402, height: 874), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: view, backend: backend)
            graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets())
            return graph
        }
    }

    @Test func nestedStackOwnsOneBarAboveTheFormAndKeyboard() throws {
        struct Screen: View {
            @State private var open = false
            var body: some View {
                Button("Open") { open = true }
                    .sheet(isPresented: $open) {
                        NavigationStack {
                            ScrollView { Text("First").frame(height: 1200, alignment: .top) }
                                .navigationTitle("Editor")
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { open = false } }
                                    ToolbarItem(placement: .confirmationAction) { Button("Save") { open = false } }
                                }
                        }
                    }
            }
        }
        let host = phone(Screen())
        host.tap("Open")
        host.finishAnimations()
        let sheet = try #require(host.allViews.first { view in
            if case .effect(.clip) = view.content { return view.absoluteFrame.minY == 62 }
            return false
        })
        #expect(sheet.absoluteFrame == CGRect(x: 0, y: 62, width: 402, height: 812))
        let corners = UnevenRoundedRectangle(topLeadingRadius: 44, topTrailingRadius: 44)
        #expect(sheet.content == .effect(.clip(corners.path(in: CGRect(origin: .zero, size: sheet.frame.size)))))
        let modal = try #require(host.allViews.first { $0.accessibility?.traits.contains(.isModal) == true })
        #expect(modal.absoluteFrame == CGRect(x: 0, y: 0, width: 402, height: 874))
        #expect(modal.allDescendants.contains { $0.text == "Editor" })
        #expect(host.views(withText: "Editor").count == 1)
        #expect(host.views(withText: "Save").count == 1)
        #expect(host.views(withText: "Cancel").count == 1)
        #expect(host.view(withText: "Editor")?.absoluteFrame.minY == 136)
        #expect(host.view(withText: "First")?.absoluteFrame.minY == 184)
        #expect(host.view(withText: "Save")?.absoluteFrame.midY == 100)
        #expect(host.view(withText: "Cancel")?.absoluteFrame.midY == 100)
        #expect(host.graph.windowToolbar.items.isEmpty)
        for label in ["Cancel", "Save"] {
            let text = try #require(host.view(withText: label)).absoluteFrame
            let face = try #require(host.allViews.first { view in
                guard case .drawing = view.content else { return false }
                return view.absoluteFrame.height == 44 && view.absoluteFrame.contains(text)
            })
            #expect(face.absoluteFrame.minX == text.minX - 16)
            #expect(face.absoluteFrame.maxX == text.maxX + 16)
        }
        let scroll = try #require(host.allViews.first { if case .scrollView = $0.content { return true }; return false })
        host.graph.setSafeAreaInsets(container: safe, keyboard: EdgeInsets(bottom: 328))
        host.flush()
        host.finishAnimations()
        guard case .scrollView(let content) = scroll.content else { Issue.record("Expected scroll content"); return }
        #expect(scroll.absoluteFrame.maxY - content.indicatorInsets.bottom == 546)
        #expect(host.view(withText: "First")?.absoluteFrame.minY == 184)
        #expect(host.view(withText: "Save")?.absoluteFrame.midY == 100)
        host.tap("Cancel")
        host.finishAnimations()
        #expect(!host.graph.canGoBack)
        #expect(host.view(withText: "Editor") == nil)
    }

    @Test func bareSheetUsesLiveToolbarAndDismissEnvironment() throws {
        struct Actions: View {
            @Environment(\.dismiss) private var dismiss
            @State private var ready = false

            var body: some View {
                Button("Prepare") { ready = true }
                    .navigationTitle("Inline")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(ready ? "Finish" : "Wait") { dismiss() }.disabled(!ready)
                        }
                    }
                    .presentationCornerRadius(12)
            }
        }
        struct Screen: View {
            @State private var open = false
            var body: some View {
                Button("Start") { open = true }.sheet(isPresented: $open) { Actions() }
            }
        }
        let host = phone(Screen())
        host.tap("Start")
        host.finishAnimations()
        #expect(host.view(withText: "Inline")?.absoluteFrame.midX == 201)
        let waiting = try #require(host.view(withText: "Wait"))
        #expect(waiting.absoluteFrame.midY == 100)
        guard case .text(let label) = waiting.content else { Issue.record("Expected the Wait label"); return }
        #expect(label.color == Color.rgb(176 / 255, 176 / 255, 176 / 255))
        host.tap("Wait")
        #expect(host.graph.canGoBack)
        host.tap("Prepare")
        #expect(host.view(withText: "Wait") == nil)
        #expect(host.views(withText: "Finish").count == 1)
        let sheet = try #require(host.allViews.first { if case .effect(.clip) = $0.content { return true }; return false })
        let corners = UnevenRoundedRectangle(topLeadingRadius: 12, topTrailingRadius: 12)
        #expect(sheet.content == .effect(.clip(corners.path(in: CGRect(origin: .zero, size: sheet.frame.size)))))
        host.tap("Finish")
        host.finishAnimations()
        #expect(!host.graph.canGoBack)
    }

    @Test func barFaceTransmitsTheGroundAndFallsOffInsideTheRim() throws {
        // iOS 27.3 at 3x. Sample clear of ink and of the four rim pixels.
        let samples: [(ColorScheme, [Int], [Int], [Int], [Int], [Int])] = [
            (.light, [255, 255, 255], [253, 253, 253], [249, 249, 249], [253, 253, 253], [192, 192, 192]),
            (.light, [242, 242, 247], [247, 247, 252], [243, 243, 248], [248, 248, 252], [188, 188, 191]),
            (.dark, [0, 0, 0], [32, 32, 32], [31, 31, 31], [38, 38, 38], [10, 10, 10]),
            (.dark, [28, 28, 30], [59, 59, 61], [58, 58, 60], [64, 64, 67], [25, 25, 27])
        ]
        for (scheme, ground, middle, quarter, edge, inactive) in samples {
            for width in [44, 78] {
                for dimmed in [false, true] {
                    let host = phone(PhoneBarCapsule(reflects: !dimmed)
                        .frame(width: CGFloat(width), height: 44).environment(\.colorScheme, scheme))
                    let commands = try #require(host.allViews.compactMap { view -> [DrawCommand]? in
                        guard case .drawing(let commands) = view.content else { return nil }
                        return commands
                    }.first)
                    guard case .fill(_, let paint) = commands.last else {
                        Issue.record("Missing bar fill")
                        return
                    }
                    let additive = commands.contains {
                        if case .state(let state) = $0 { return state.blendMode == .plusLighter }
                        return false
                    }
                    #expect(additive == (scheme == .dark))
                    for (depth, expected) in [(66, middle), (33, quarter), (6, edge)] {
                        let color: Color.Resolved
                        switch paint {
                        case .color(let flat): color = flat
                        case .gradient(let gradient):
                            let stop = try #require(gradient.stops.first { abs($0.location * 132 - CGFloat(depth)) < 0.01 })
                            color = stop.color
                        case .mesh, .shader, .image:
                            Issue.record("Unexpected paint for a phone bar")
                            return
                        }
                        // Each 1/255 shadow rounds down one level on light grounds.
                        let shadow = !dimmed && !additive && depth > 6 ? 3 : 0
                        var pixel = zip(ground, [color.red, color.green, color.blue]).map { base, tint in
                            let background = Float(base - shadow) * (additive ? 1 : 1 - color.opacity)
                            return Int((background + 255 * tint * color.opacity).rounded())
                        }
                        if dimmed {
                            pixel = pixel.map { Int((Double($0) * (scheme == .dark ? 0.52 : 0.8)).rounded()) }
                        }
                        let target = dimmed ? inactive : expected
                        let error = zip(pixel, target).map { abs($0 - $1) }.max()!
                        #expect(error <= (depth == 66 || dimmed ? 1 : 2), "ground \(ground), depth \(depth), got \(pixel), wanted \(target)")
                    }
                }
            }
        }
    }

    @Test func glassBandsStraddleTheFaceAndCastTheirShadowBelowIt() throws {
        for scheme in [ColorScheme.light, .dark] {
            let host = phone(PhoneBarCapsule().frame(width: 44, height: 44).environment(\.colorScheme, scheme))
            let shapes = host.allViews.compactMap { view -> (CGRect, ResolvedShape)? in
                guard case .shape(let shape) = view.content else { return nil }
                return (view.absoluteFrame, shape)
            }
            let face = try #require(host.allViews.first { if case .drawing = $0.content { return true }; return false }).absoluteFrame
            let shadows = shapes.filter { $0.1.fill != nil && $0.0.width > 44 }
            try #require(shadows.count == 3)
            for (shadow, depth) in zip(shadows, [15, 24, 32]) {
                #expect(abs((shadow.0.maxY - face.maxY) * 3 - CGFloat(depth)) < 0.001)
            }
            let bands = shapes.filter { $0.1.strokeStyle != nil }.sorted { $0.0.width > $1.0.width }
            try #require(bands.count == 4)
            let outer = try #require(bands[1].1.gradient)
            #expect(outer.stops.first?.color.opacity == 0.10)
            #expect(outer.stops[2].color.opacity == 0.33)
            let inner = try #require(bands[2].1.gradient)
            #expect(inner.stops.first?.color.opacity == (scheme == .dark ? 0.22 : 1))
            #expect(inner.stops[2].color.opacity == 0)
        }
    }

    @Test func toolbarFollowsAppearanceWithoutRebuildingItems() throws {
        let host = phone(NavigationStack {
            Text("Page")
                .navigationTitle("Home")
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) { Button("Add", systemImage: "plus") {} }
                }
        })
        for scheme in [ColorScheme.light, .dark, .light] {
            host.graph.setEnvironment { $0.colorScheme = scheme }
            host.flush()
            host.finishAnimations()
            let symbol = try #require(host.allViews.first { if case .image = $0.content { return true }; return false })
            let capsule = try #require(host.allViews.first { view in
                guard case .drawing = view.content else { return false }
                return view.frame.size == CGSize(width: 44, height: 44)
            })
            guard case .image(let image) = symbol.content, case .drawing(let commands) = capsule.content,
                  case .fill(_, .gradient(let face)) = commands.last else {
                Issue.record("Expected symbol and capsule")
                return
            }
            let middle = try #require(face.stops.first { $0.location == 0.5 })
            #expect(middle.color.opacity == (scheme == .dark ? Float(31) / 255 : 0.67))
            #expect(image.pointSize == 22 && image.weight == .regular)
            #expect(image.tint == Color.primary.resolve(in: host.graph._environment))
        }
    }
}
