import Foundation
import Observation
import Testing
@testable import _SwiftUICore
import SwiftUIHeadless
@MainActor @Observable private final class PhoneListRows { var names: [String] = [] }


@MainActor
struct PhoneListTests {
    private func phone<V: View>(_ view: V, width: CGFloat = 402, height: CGFloat = 874,
                                insets: EdgeInsets = EdgeInsets(top: 62, bottom: 34)) -> TestHost {
        TestHost(size: CGSize(width: width, height: height), interfaceFamily: .phone) { backend in
            let graph = ViewGraph(rootView: view, backend: backend)
            graph.setSafeAreaInsets(container: insets, keyboard: EdgeInsets())
            return graph
        }
    }

    private func cells(_ host: TestHost) -> [HeadlessView] {
        let scroll = host.allViews.first { if case .scrollView = $0.content { return true }; return false }
        return (scroll?.allDescendants ?? []).filter { view in
            if case .effect(.clip) = view.content { return view.frame.height >= 44 }
            return false
        }
    }

    private func separators(_ host: TestHost) -> [CGRect] {
        host.allViews.compactMap { view in
            guard case .color = view.content, view.frame.height > 0, view.frame.height <= 1 else { return nil }
            return view.absoluteFrame
        }
    }

    @Test func groupedNavigationRowsUseFullWidthTargetsAndTextAlignedSeparators() throws {
        let host = phone(NavigationStack {
            List {
                NavigationLink(value: 1) {
                    HStack(spacing: 8) {
                        Color.blue.frame(width: 21, height: 16)
                        Text("Home")
                        Spacer()
                        Text("2")
                    }
                }
                NavigationLink("Garden", value: 2)
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Lists")
            .navigationDestination(for: Int.self) { value in Text("Page \(value)") }
        })
        let first = try #require(host.view(withText: "Home"))
        #expect(first.absoluteFrame.minX == 65)
        guard case .text(let text) = first.content else { Issue.record("Expected a row label"); return }
        #expect(text.font.size == 17)
        let button = try #require(host.allViews.first { view in
            if case .button = view.content { return view.allDescendants.contains { $0.text == "Home" } }
            return false
        })
        #expect(button.absoluteFrame == CGRect(x: 16, y: 168, width: 370, height: 52))
        let line = try #require(separators(host).first)
        #expect(line.minX == first.absoluteFrame.minX && line.maxX == 366 && line.maxY == 220)
        #expect(host.backend.unsupported.isEmpty)
        host.tap("Home")
        host.finishAnimations()
        #expect(host.texts.contains("Page 1"))
    }

    @Test func groupedFormSharesRowLayoutAndSeparatesSections() throws {
        let host = phone(Form {
            Section("Tasks") {
                Text("First")
                Text("Second")
            }
            Section {
                Text("Third")
            } footer: {
                Text("Details")
            }
        })
        let rows = cells(host)
        try #require(rows.count == 3)
        for (row, pixel) in zip(rows, [307, 463, 724]) {
            let frame = row.absoluteFrame
            #expect(frame.minX == 16 && frame.size == CGSize(width: 370, height: 52))
            #expect(abs(frame.minY * 3 - CGFloat(pixel)) < 0.001)
        }
        let title = try #require(host.view(withText: "Tasks"))
        #expect(host.allViews.contains { view in
            view.accessibility?.traits.contains(.isHeader) == true && (view === title || view.allDescendants.contains { $0 === title })
        })
        #expect(title.absoluteFrame.minX == 36)
        let foot = try #require(host.view(withText: "Details"))
        #expect(foot.absoluteFrame.minX == 36 && abs(foot.absoluteFrame.minY - 301 - 1.0 / 3) < 0.001)
        guard case .text(let text) = foot.content else { Issue.record("Expected a footer"); return }
        #expect(text.font.size == 13)
        #expect(separators(host).count == 1)
    }

    @Test func plainFormRowsSkipUnusedInteractionsAndKeepOptionalTraits() throws {
        let host = phone(Form { Text("First"); Text("Second") })
        #expect(host.tracer.count(.body) { $0.hasSuffix("/_ListRowInteractions") } == 0)
        #expect(host.tracer.count(.body) { $0.hasSuffix("/_TypeSelectRow") } == 0)
        #expect(cells(host).count == 2 && separators(host).count == 1)

        struct Notes: View {
            let model: PhoneListRows
            var body: some View {
                Form {
                    TextField("Title", text: .constant("Draft")).badge(model.names.count)
                    Text("Archive").swipeActions { Button("Move") {} }
                }
            }
        }
        let rows = PhoneListRows()
        let editor = phone(Notes(model: rows))
        let field = try #require(editor.allViews.first { if case .textField = $0.content { return true }; return false })
        #expect(!editor.texts.contains("2"))
        rows.names = ["One", "Two"]
        editor.flush()
        #expect(editor.texts.contains("2"))
        #expect(editor.allViews.contains { $0 === field })
        #expect(editor.allViews.contains { $0.accessibility?.actions.contains { $0.kind == .named("Move") } == true })
    }

    @Test func transformedTraitsFollowSurvivingRowsAfterReordering() throws {
        struct Rows: View {
            let model: PhoneListRows
            var body: some View {
                let reversed = model.names.first == "B"
                Form {
                    ForEach(model.names, id: \.self) { name in Text(name) }
                        .listRowSeparator(.hidden, edges: .top)
                        .listRowSeparator(reversed ? .hidden : .automatic, edges: .bottom)
                        .listRowInsets(.leading, reversed ? 32 : 20)
                }
            }
        }
        let rows = PhoneListRows()
        rows.names = ["A", "B"]
        let host = phone(Rows(model: rows))
        let label = try #require(host.view(withText: "A"))
        let initial = host.graph.graph.liveAttributeCount
        let x = label.absoluteFrame.minX
        for _ in 0..<5 {
            #expect(separators(host).count == 1)
            rows.names.reverse()
            host.flush()
            #expect(host.view(withText: "A") === label)
            #expect(label.absoluteFrame.minX == x + 12)
            #expect(separators(host).isEmpty)
            rows.names.reverse()
            host.flush()
            #expect(host.view(withText: "A") === label)
            #expect(label.absoluteFrame.minX == x)
        }
        let added = host.graph.graph.liveAttributeCount - initial
        #expect(added == 0, "Retained \(added) attributes after reordering the same rows")
    }

    @Test func changingSectionMarginsKeepsTheEditingField() throws {
        struct Notes: View {
            let rows: PhoneListRows
            var body: some View {
                Form {
                    Section {
                        TextField("Title", text: .constant("Draft"))
                        Text("Next")
                    }
                    .listSectionMargins(.leading, rows.names.isEmpty ? nil : 42)
                }
            }
        }
        let rows = PhoneListRows()
        let host = phone(Notes(rows: rows))
        let field = try #require(host.allViews.first { if case .textField = $0.content { return true }; return false })
        let original = field.absoluteFrame
        #expect(cells(host).first?.absoluteFrame.minX == 16)
        rows.names = ["A"]
        host.flush()
        #expect(cells(host).first?.absoluteFrame.minX == 42)
        #expect(host.allViews.contains { $0 === field })
        #expect(field.absoluteFrame.minX == original.minX + 26)
        rows.names = []
        host.flush()
        #expect(host.allViews.contains { $0 === field })
        #expect(field.absoluteFrame == original)
    }

    @Test(arguments: [false, true])
    func footersKeepTheirInsetsAcrossLineCountsAndRowHeights(twoLines: Bool) throws {
        let note = twoLines ? "One\nTwo" : "One"
        let host = phone(NavigationStack {
            Form {
                Section { Text("Short") } footer: { Text(note) }
                Section { Text("Tall").frame(height: 65) } footer: { Text(note) }
                Section("Titled") { Text("End") }
            }.navigationTitle("Notes").navigationBarTitleDisplayMode(.inline)
        })
        let rows = cells(host)
        let notes = host.views(withText: note)
        try #require(rows.count == 3 && notes.count == 2)
        for (row, foot) in zip(rows, notes) {
            #expect(abs(foot.absoluteFrame.minY - row.absoluteFrame.maxY - 8) < 0.001)
        }
        let gap = rows[1].absoluteFrame.minY - notes[0].absoluteFrame.maxY
        #expect(abs(gap - 6 - 53.0 / 3) < 0.001)
        let titled = rows[2].absoluteFrame.minY - notes[1].absoluteFrame.maxY
        #expect(abs(titled - 6 - 121.0 / 3) < 0.001)
    }

    @Test(arguments: [false, true])
    func consecutiveTitledGroupsKeepTheirMeasuredSpacing(footer: Bool) throws {
        let host = phone(List {
            ForEach(1...3, id: \.self) { index in
                if footer {
                    Section { Text("Row \(index)") } header: {
                        Text("Header \(index)")
                    } footer: {
                        // Match the measured line. Headless rounds 13 pt text up to 16 pt.
                        Text("Footer \(index)").frame(height: 47.0 / 3)
                    }
                } else {
                    Section("Header \(index)") { Text("Row \(index)") }
                }
            }
        }.listStyle(.insetGrouped).environment(\.displayScale, 3))
        let rows = cells(host)
        try #require(rows.count == 3)
        for (index, pixel) in (footer ? [307, 673, 1039] : [307, 637, 966]).enumerated() {
            #expect(abs(rows[index].absoluteFrame.minY * 3 - CGFloat(pixel)) <= 1)
        }
    }

    @Test func groupedHeaderAndSeparatorAlignWithTheThreeTimesGrid() throws {
        let host = phone(NavigationStack {
            List { Section("Trees") { Text("Elm"); Text("Pine") } }
                .navigationTitle("Forest")
        }.environment(\.displayScale, 3))
        let line = try #require(separators(host).first)
        #expect(abs(line.minY * 3 - 778) < 0.001)
        #expect(line.height * 3 == 3)
    }

    @Test func singleAndSwipeableRowsUseTheSameContinuousCorners() throws {
        let host = phone(List {
            Section { Text("Small") }
            Section {
                Text("Start").swipeActions { Button("Move") {} }
                Text("End")
            }
        })
        let rows = cells(host)
        try #require(rows.count == 3)
        for (index, row) in rows.enumerated() {
            let top: CGFloat = index == 2 ? 0 : 26
            let bottom: CGFloat = index == 1 ? 0 : 26
            let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                               bottomTrailingRadius: bottom, topTrailingRadius: top)
            #expect(row.content == .effect(.clip(shape.path(in: CGRect(origin: .zero, size: row.frame.size)))))
        }
    }

    @Test func inlineGroupsLeaveScrollableSpaceBeforeTheFirstSection() throws {
        let form = phone(NavigationStack {
            Form { Text("Name") }.navigationTitle("Edit").navigationBarTitleDisplayMode(.inline)
        })
        let grouped = phone(NavigationStack {
            List { Section("Type") { Text("Oak") } }.listStyle(.insetGrouped)
                .navigationTitle("Trees").navigationBarTitleDisplayMode(.inline)
        })
        let plain = phone(NavigationStack {
            List { Text("Tree") }.listStyle(.plain)
                .navigationTitle("Trees").navigationBarTitleDisplayMode(.inline)
        })
        let plainHeader = phone(NavigationStack {
            List { Section("Type") { Text("Oak") } }.listStyle(.plain)
                .navigationTitle("Trees").navigationBarTitleDisplayMode(.inline)
        })
        let first = try #require(cells(plainHeader).first)
        #expect(abs(first.absoluteFrame.minY - (178 + 1.0 / 3)) < 0.001)
        #expect(cells(form).first?.absoluteFrame.minY == 151)
        let titled = try #require(cells(grouped).first)
        #expect(abs(titled.absoluteFrame.minY - (156 + 1.0 / 3)) < 0.001)
        #expect(cells(plain).first?.absoluteFrame.minY == 116)
        #expect(!form.graph.needsUpdate && !grouped.graph.needsUpdate)
    }

    @Test(arguments: [false, true])
    func groupedSheetFirstCardFollowsItsNavigationBar(header: Bool) throws {
        @ViewBuilder var rows: some View {
            if header {
                List { Section("Details") { Text("First") } }.listStyle(.insetGrouped)
            } else {
                Form { Text("First") }
            }
        }
        func check<V: View>(_ content: V, top: CGFloat) throws {
            let host = phone(Text("Page").sheet(isPresented: .constant(true)) { content })
            host.finishAnimations()
            let first = try #require(cells(host).first)
            #expect(abs(first.absoluteFrame.minY - top) < 0.001)
        }

        let headerHeight: CGFloat = 40 + 1.0 / 3
        let bare: CGFloat = 62 + (header ? headerHeight : 35)
        let inline: CGFloat = 132 + (header ? headerHeight : 35)
        try check(rows, top: bare)
        try check(NavigationStack { rows }, top: bare)
        try check(NavigationStack {
            rows.toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") {} }
                ToolbarItem(placement: .confirmationAction) { Button("Done") {} }
            }
        }, top: inline)
        try check(NavigationStack {
            rows.navigationTitle("Edit Task").navigationBarTitleDisplayMode(.inline)
        }, top: inline)
        try check(NavigationStack { rows.navigationTitle("Edit Task") }, top: 184 + (header ? headerHeight : 0))
    }

    @Test func inlineSheetStartsTheFirstGroupRelativeToItsOwnBar() throws {
        struct Screen: View {
            @State var show = false
            var body: some View {
                Button("Open") { show = true }.sheet(isPresented: $show) {
                    NavigationStack {
                        Form { Section { Text("Species") } }
                            .navigationTitle("Tree").navigationBarTitleDisplayMode(.inline)
                    }
                }
            }
        }
        let host = phone(Screen())
        host.tap("Open")
        host.finishAnimations()
        let first = try #require(cells(host).first)
        #expect(abs(first.absoluteFrame.minY - 167) < 0.001)
    }

    @Test(arguments: [ColorScheme.light, .dark])
    func groupedSheetColorsFollowTheDetentAndBackground(scheme: ColorScheme) throws {
        struct Rows: View {
            var body: some View {
                List {
                    Text("First")
                    Text("Second").listRowBackground(Color.green).listRowSeparatorTint(.red)
                    Text("Third")
                }.listStyle(.insetGrouped)
            }
        }

        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        let dark = scheme == .dark
        for (detent, custom) in [(PresentationDetent.medium, false), (.large, false), (.medium, true)] {
            let host = phone(Text("Page").sheet(isPresented: .constant(true)) {
                if custom {
                    Rows().presentationDetents([detent]).presentationBackground(Color.yellow)
                } else {
                    Rows().presentationDetents([detent])
                }
            }.environment(\.colorScheme, scheme))
            host.finishAnimations()

            let rows = cells(host)
            try #require(rows.count == 3)
            let fills = rows.compactMap { row in
                row.allDescendants.compactMap { view -> Color.Resolved? in
                    guard view.frame.size == row.frame.size, case .color(let color) = view.content else { return nil }
                    return color
                }.first
            }
            try #require(fills.count == 3)
            let glass = detent == .medium && !custom
            let card = glass ? Color.rgb(0, 0, 0.12, 0.067) : Color.rgb(1, 1, 1)
            let darkCard = glass ? Color.rgb(1, 1, 1, 0.08) : Color.rgb(44 / 255, 44 / 255, 46 / 255)
            let expected = dark ? darkCard : card
            #expect(fills[0].red == expected.red && fills[0].blue == expected.blue)
            #expect(abs(fills[0].opacity - expected.opacity) < 0.001)
            #expect(fills[1] == Color.green.resolve(in: environment))

            let dividers = host.allViews.compactMap { view -> Color.Resolved? in
                guard view.frame.width > 0, view.frame.height > 0, view.frame.height <= 1,
                      case .color(let color) = view.content else { return nil }
                return color
            }
            try #require(dividers.count == 2)
            let lightLine = Color.rgb(0, 0, 0, glass ? 0.105 : 0.09)
            let darkLine = glass ? Color.rgb(188 / 255, 188 / 255, 194 / 255, 0.22) : Color.rgb(1, 1, 1, 0.13)
            let expectedLine = dark ? darkLine : lightLine
            #expect(dividers[0].red == expectedLine.red && dividers[0].blue == expectedLine.blue)
            #expect(abs(dividers[0].opacity - expectedLine.opacity) < 0.001)
            #expect(dividers[1] == Color.red.resolve(in: environment))

            let ground = _PhoneNavigationLevel.sheetBackground.resolve(in: environment)
            let hasGround = host.allViews.contains { view in
                if case .shape(let shape) = view.content { return shape.fill == ground }
                return false
            }
            #expect(hasGround == !glass)
        }
    }

    @Test func formRowsFitContentInsideTheirVerticalInsets() throws {
        let host = phone(Form {
            Text("Short")
            Toggle("Light", isOn: .constant(true))
            Picker("Type", selection: Binding.constant(1)) { Text("Oak").tag(1) }.pickerStyle(.menu)
            DatePicker("Day", selection: .constant(Date()), displayedComponents: .date)
            Stepper("Count", value: .constant(1))
            VStack(spacing: 0) { Text("One"); Text("Two") }
            DatePicker("Time", selection: .constant(Date()), displayedComponents: .hourAndMinute)
        })
        let rows = cells(host)
        try #require(rows.count == 7)
        #expect(rows[6].frame.height == 66)
        #expect(rows.prefix(3).map(\.frame.height) == [52, 52, 52])
        #expect(abs(rows[3].frame.height - 64 - 2.0 / 3) < 0.001)
        #expect(rows[4].frame.height == 52)
        let chip = try #require(rows[3].allDescendants.first { view in
            if case .shape = view.content { return true }
            return false
        })
        #expect(abs(chip.frame.height - 34 - 1.0 / 3) < 0.001)
        #expect(abs(chip.absoluteFrame.minY - rows[3].absoluteFrame.minY - 15) <= 1.0 / 3)
        #expect(rows[5].frame.height == 2 * (host.view(withText: "One")?.frame.height ?? 0) + 30)
    }

    @Test func controlsShareTheFormMinimumRowHeight() {
        let host = phone(Form {
            Toggle("Due", isOn: .constant(true))
            Picker("Sort", selection: Binding.constant(0)) { Text("Manual").tag(0) }
        })
        #expect(cells(host).map(\.frame.height) == [52, 52])
    }

    @Test func plainRowsHonorInsetsAndSeparatorTraits() throws {
        let host = phone(List {
            Text("Top").alignmentGuide(.listRowSeparatorLeading) { _ in 32 }
            Text("Middle").listRowSeparator(.hidden)
            Text("Bottom").listRowInsets(.leading, 8)
        }.listStyle(.plain))
        #expect(cells(host).map(\.absoluteFrame) == [
            CGRect(x: 0, y: 62, width: 402, height: 52),
            CGRect(x: 0, y: 114, width: 402, height: 52),
            CGRect(x: 0, y: 166, width: 402, height: 52)
        ])
        let line = try #require(separators(host).first)
        #expect(separators(host).count == 1 && line.minX == 48 && line.maxX == 402)
        #expect(host.view(withText: "Bottom")?.absoluteFrame.minX == 8)
    }

    @Test func landscapeUsesSafeEdgesAndUpdatesOnRotation() throws {
        let host = phone(NavigationStack { List { Text("Row") } }, width: 874, height: 402,
                         insets: EdgeInsets(leading: 62, bottom: 21, trailing: 62))
        let wide = try #require(cells(host).first)
        #expect(wide.absoluteFrame == CGRect(x: 62, y: 0, width: 750, height: 52))
        host.graph.setProposedSize(ProposedViewSize(width: 600, height: 402))
        host.flush()
        #expect(cells(host).first?.absoluteFrame == CGRect(x: 62, y: 0, width: 476, height: 52))
        host.graph.setProposedSize(ProposedViewSize(width: 402, height: 874))
        host.graph.setSafeAreaInsets(container: EdgeInsets(top: 62, bottom: 34), keyboard: EdgeInsets())
        host.flush()
        #expect(cells(host).first?.absoluteFrame == CGRect(x: 16, y: 62, width: 370, height: 52))
    }

    @Test func rtlLinkPutsDecorativeChevronOnTheLeft() throws {
        let host = phone(List {
            NavigationLink("Next") { Text("Detail") }
            Text("Last")
        }.environment(\.layoutDirection, .rightToLeft))
        let symbol = try #require(host.allViews.first { view in
            if case .shape(let shape) = view.content { return shape.lineWidth == 1.92 }
            return false
        })
        if case .shape(let mark) = symbol.content {
            try #require(mark.path.elements.count == 3)
            guard case .move(let base) = mark.path.elements.first,
                  case .line(let point) = mark.path.elements[1] else {
                Issue.record("Missing disclosure path")
                return
            }
            #expect(point.x < base.x)
        }
        #expect(symbol.accessibility?.isHidden == true)
        #expect(abs(symbol.absoluteFrame.midX - (36 + 35.0 / 6)) < 0.001)
        #expect(host.view(withText: "Next")?.absoluteFrame.maxX == 366)
        #expect(separators(host).first?.minX == 36 && separators(host).first?.maxX == 366)
    }

    @Test func dynamicRowsReplaceEmptyStateAndGrowWithTypeSize() throws {
        struct Screen: View {
            let rows: PhoneListRows
            var body: some View {
                List {
                    ForEach(rows.names, id: \.self) { Text($0) }
                }
                .overlay { if rows.names.isEmpty { Text("Empty") } }
                .dynamicTypeSize(.accessibility3)
                .environment(\.colorScheme, .dark)
            }
        }
        let rows = PhoneListRows()
        let host = phone(Screen(rows: rows))
        #expect(host.texts == ["Empty"] && cells(host).isEmpty)
        rows.names = ["One", "Two"]
        host.flush()
        #expect(host.texts == ["One", "Two"] && cells(host).count == 2)
        let cell = try #require(cells(host).first)
        #expect(cell.frame.height > 52)
        let card = try #require(cell.allDescendants.first { view in
            if case .color(let color) = view.content { return color.red == Float(28.0 / 255.0) }
            return false
        })
        #expect(card.frame.size == cell.frame.size)
        rows.names = ["Two"]
        host.flush()
        #expect(separators(host).isEmpty && cells(host).count == 1)
    }
}
