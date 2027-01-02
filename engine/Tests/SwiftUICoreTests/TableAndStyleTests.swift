import Foundation
import Observation
import SwiftUIHeadless
import Testing
@testable import _SwiftUICore

@MainActor
@Suite(.serialized)
struct TableAndStyleTests {
    fileprivate struct Row: Identifiable {
        let id: Int
        let name: String
        let amount: Int
        var children: [Row]?
    }

    @Observable fileprivate final class Settings {
        var columns = TableColumnCustomization<Row>()
        var expanded = false
        var tab = 0
    }

    private struct Columns: TableColumnContent {
        typealias TableRowValue = Row
        typealias TableColumnSortComparator = KeyPathComparator<Row>

        var tableColumnBody: some TableColumnContent<Row, KeyPathComparator<Row>> {
            TableColumn("Name") { row in Text(verbatim: row.name) }
                .customizationID("name")
            TableColumn("Amount") { row in Text(verbatim: String(row.amount)) }
                .alignment(.numeric)
                .customizationID("amount")
        }
    }

    @Test func columnContentVisibilityAndNumericAlignmentAreRendered() throws {
        let settings = Settings()
        let bind = Binding(get: { settings.columns }, set: { settings.columns = $0 })
        let host = TestHost(Table([Row(id: 1, name: "Record", amount: 41)], columnCustomization: bind) {
            Columns()
        }, size: CGSize(width: 360, height: 220))
        let header = try #require(host.view(withText: "Amount"))
        let value = try #require(host.view(withText: "41"))
        #expect(value.absoluteFrame.minX > header.absoluteFrame.minX)
        settings.columns[visibility: "amount"] = .hidden
        host.flush()
        #expect(!host.texts.contains("Amount") && !host.texts.contains("41") && host.texts.contains("Record"))

        let bytes = try JSONEncoder().encode(settings.columns)
        let restored = try JSONDecoder().decode(TableColumnCustomization<Row>.self, from: bytes)
        #expect(restored[visibility: "amount"] == .hidden)
        settings.columns[visibility: "amount"] = .visible
        host.flush()
        #expect(host.texts.contains("Amount") && host.texts.contains("41"))
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func disclosureRowsExposeTheirChildrenAndHeader() throws {
        let parent = Row(id: 1, name: "Parent", amount: 3)
        let child = Row(id: 2, name: "Child", amount: 8)
        let heading = Row(id: 3, name: "Header", amount: 0)
        let settings = Settings()
        let host = TestHost(Table(of: Row.self) {
            Columns()
        } rows: {
            TableHeaderRowContent(heading) { Text("Group heading") }
            DisclosureTableRow(parent, isExpanded: Binding(get: { settings.expanded }, set: { settings.expanded = $0 })) {
                TableRow(child)
            }
        })
        #expect(host.texts.contains("Group heading"))
        #expect(host.texts.contains("Parent") && !host.texts.contains("Child"))
        let expand = try #require(host.allViews.first { $0.accessibility?.label == "Expand row" }?.node?.actions.primary)
        expand()
        host.flush()
        #expect(settings.expanded && host.texts.contains("Child"))
        let collapse = try #require(host.allViews.first { $0.accessibility?.label == "Collapse row" }?.node?.actions.primary)
        collapse()
        host.flush()
        #expect(!settings.expanded && !host.texts.contains("Child"))
    }

    @Test func hierarchicalTableAndItsStyleRenderInTheSameGraph() throws {
        struct Style: TableStyle {
            func makeBody(configuration: Configuration) -> some View {
                VStack { Text("Summary"); configuration.content }
            }
        }
        let data = [Row(id: 1, name: "Folder", amount: 2, children: [Row(id: 2, name: "Record", amount: 1)])]
        let host = TestHost(Table(data, children: \.children) { Columns() }.tableStyle(Style()))
        #expect(host.texts.contains("Summary") && host.texts.contains("Folder") && !host.texts.contains("Record"))
        let expand = try #require(host.allViews.first { $0.accessibility?.label == "Expand row" }?.node?.actions.primary)
        expand()
        host.flush()
        #expect(host.texts.contains("Record"))
    }

    @Test func namedStyleControlsKeepTheirActions() {
        let settings = Settings()
        var pressed = 0
        let host = TestHost(VStack {
            Picker("Section", selection: Binding(get: { settings.tab }, set: { settings.tab = $0 })) {
                Text("Inbox").tag(0)
                Text("Review").tag(1)
            }.pickerStyle(.tabs)
            Button("Confirm") { pressed += 1 }.buttonStyle(.glassProminent)
        }, interfaceFamily: .phone)
        host.tap("Review")
        host.tap("Confirm")
        #expect(settings.tab == 1 && pressed == 1)
        #expect(host.allViews.contains { $0.accessibility?.traits.contains(.isTabBar) == true })
    }

    @Test(arguments: [LayoutDirection.leftToRight, .rightToLeft])
    func wheelPickerUpdatesItsDateWithinTheRange(direction: LayoutDirection) throws {
        var calendar = Calendar(identifier: .gregorian)
        let zone = TimeZone(secondsFromGMT: 0)!
        calendar.timeZone = zone
        func day(_ value: Int) -> Date {
            calendar.date(from: DateComponents(year: 2024, month: 4, day: value, hour: 13))!
        }
        var selected = day(12)
        let selection = Binding(get: { selected }, set: { selected = $0 })
        let host = TestHost(DatePicker("Date", selection: selection, in: day(11)...day(14), displayedComponents: .date)
            .datePickerStyle(.wheel)
            .environment(\.layoutDirection, direction)
            .environment(\.calendar, calendar)
            .environment(\.locale, Locale(identifier: "en_US"))
            .environment(\.timeZone, zone), interfaceFamily: .phone)
        var centers = [CGFloat]()
        for label in ["Month, Apr", "Day, 12", "Year, 2024"] {
            let selectedRow = try #require(host.allViews.first { $0.accessibility?.label == label })
            #expect(selectedRow.accessibility?.traits.contains(.isSelected) == true)
            let column = try #require(host.allViews.first { view in
                guard case .scrollView = view.content else { return false }
                return view.allDescendants.contains { $0 === selectedRow }
            })
            let center = selectedRow.absoluteFrame.midY - column.contentOffset.y
            #expect(abs(center - column.absoluteFrame.midY) < 0.01)
            centers.append(selectedRow.absoluteFrame.midX)
        }
        #expect((centers[0] < centers[2]) == (direction == .leftToRight))
        let day13 = try #require(host.allViews.first { $0.accessibility?.label == "Day, 13" },
                                 "Expected day 13 among \(host.allViews.compactMap { $0.accessibility?.label })")
        let choose = try #require(day13.node?.actions.primary)
        choose()
        host.flush()
        #expect(calendar.component(.day, from: selected) == 13)
        #expect(calendar.component(.hour, from: selected) == 13)
        #expect(host.backend.unsupported.isEmpty)
    }

    @Test func customDateAndEditorStylesWrapTheRealControls() {
        struct EditorStyle: TextEditorStyle {
            func makeBody(configuration: Configuration) -> some View {
                VStack { Text("Reflection"); configuration.content }
            }
        }
        struct DateStyle: DatePickerStyle {
            func makeBody(configuration: Configuration) -> some View {
                VStack {
                    Text(configuration.minimumDate == nil ? "No limit" : "Limited")
                    DatePicker(configuration)
                }
            }
        }
        let date = Date(timeIntervalSinceReferenceDate: 1000)
        let host = TestHost(VStack {
            DatePicker("Due", selection: .constant(date), in: date...date.addingTimeInterval(3600), displayedComponents: .date)
                .datePickerStyle(DateStyle())
            TextEditor(text: .constant("Notes")).textEditorStyle(EditorStyle())
        }, interfaceFamily: .phone)
        #expect(host.texts.contains("Limited") && host.texts.contains("Reflection"))
        #expect(host.allViews.contains { $0.accessibility?.label == "Due, Date" })
        #expect(host.allViews.contains { if case .textField = $0.content { true } else { false } })
    }
}

extension TableAndStyleTests {
    @Observable fileprivate final class TableModel: Identifiable {
        let id = 74
        var selection: Int?
        var multiple: Set<Int> = []
        var order: [KeyPathComparator<Row>] = []
        var columns = TableColumnCustomization<Row>()
    }

    @Test func hierarchicalRowsShareBindingsWithCustomColumns() throws {
        let parent = Row(id: 1, name: "Parent", amount: 42, children: [Row(id: 2, name: "Child", amount: 12)])
        let model = TableModel()
        let state = Bindable(model)
        #expect(state.id == 74)
        let table = Table([parent], children: \.children, selection: state.selection, sortOrder: state.order,
                          columnCustomization: state.columns) {
            TableColumn("Name", value: \.name, comparator: .lexical).customizationID("name")
            TableColumn("Amount") { Text(String($0.amount)) }.customizationID("amount")
        }
        let host = TestHost(table)
        #expect(host.texts.contains("Parent") && !host.texts.contains("Child"))
        let open = try #require(host.allViews.first { $0.accessibility?.label == "Expand row" }?.node?.actions.primary)
        open()
        host.flush()
        #expect(host.texts.contains("Child"))
        model.columns[visibility: "amount"] = .hidden
        host.flush()
        #expect(!host.texts.contains("42") && host.texts.contains("Parent"))
        table.selection?.select(1)
        #expect(model.selection == 1)
        let comparator = try #require(table.declaredColumns.first?.comparator)
        table.sort?.sort(comparator)
        #expect(model.order.count == 1 && model.order.first?.order == .forward)
        table.sort?.sort(comparator)
        #expect(model.order.first?.order == .reverse)
    }

    @Test func inferredAndExplicitTableRowsUseTheSameSelectionAndOrdering() {
        let row = Row(id: 3, name: "Third", amount: 3)
        let state = Bindable(TableModel())
        let sorted = Table(sortOrder: state.order) { Columns() } rows: { TableRow(row) }
        let selected = Table(selection: state.multiple, sortOrder: state.order) { Columns() } rows: { TableRow(row) }
        let explicit = Table(of: Row.self, selection: state.selection, sortOrder: state.order,
                             columnCustomization: state.columns) { Columns() } rows: { TableRow(row) }
        selected.selection?.select(3)
        explicit.selection?.select(3)
        #expect(state.wrappedValue.multiple == [3] && state.wrappedValue.selection == 3)
        #expect(sorted.rows.first?.value.id == 3 && selected.rows.first?.value.id == 3)
        #expect(explicit.rows.first?.value.id == 3 && explicit.sort != nil && explicit.customization != nil)
        #expect(sorted.sort != nil && selected.sort != nil)
    }
}
