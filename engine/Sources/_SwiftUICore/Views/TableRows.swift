import Foundation
#if canImport(CoreTransferable)
import CoreTransferable
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

public struct TableForEachContent<Data: RandomAccessCollection>: TableRowContent where Data.Element: Identifiable {
    public let data: Data
    public init(_ data: Data) { self.data = data }
    public func _tableRows(into rows: inout [TableRowEntry<Data.Element>]) {
        for value in data { rows.append(TableRowEntry(value: value)) }
    }
}

public struct TableOutlineGroupContent<Data: RandomAccessCollection>: TableRowContent where Data.Element: Identifiable {
    let data: Data
    let children: KeyPath<Data.Element, Data?>

    public init(_ data: Data, children: KeyPath<Data.Element, Data?>) {
        self.data = data
        self.children = children
    }

    public func _tableRows(into rows: inout [TableRowEntry<Data.Element>]) {
        OutlineGroup(data, children: children)._tableRows(into: &rows)
    }
}

/// A row whose leading cell contains a control for expanding its child rows.
public struct DisclosureTableRow<Label: TableRowContent, Content: TableRowContent>: TableRowContent
where Label.TableRowValue == Content.TableRowValue {
    let label: Label
    let expansion: Binding<Bool>
    let content: Content

    public init(isExpanded: Binding<Bool>, @TableRowBuilder<Label.TableRowValue> content: () -> Content, label: () -> Label) {
        self.label = label()
        expansion = isExpanded
        self.content = content()
    }

    public init<Value: Identifiable>(_ value: Value, isExpanded: Binding<Bool>, @TableRowBuilder<Value> content: () -> Content)
    where Label == TableRow<Value>, Content.TableRowValue == Value {
        self.init(isExpanded: isExpanded, content: content) { TableRow(value) }
    }

    public func _tableRows(into rows: inout [TableRowEntry<Label.TableRowValue>]) {
        var labelRows: [TableRowEntry<Label.TableRowValue>] = []
        label._tableRows(into: &labelRows)
        guard !labelRows.isEmpty else { return }
        labelRows[0].expansion = expansion
        var children = labelRows[0].children
        content._tableRows(into: &children)
        labelRows[0].children = children
        rows.append(contentsOf: labelRows)
    }
}

public struct TableHeaderRowContent<Value: Identifiable, Content: View>: TableRowContent {
    let value: Value
    let content: Content
    public init(_ value: Value, @ViewBuilder content: () -> Content) {
        self.value = value
        self.content = content()
    }

    public func _tableRows(into rows: inout [TableRowEntry<Value>]) {
        var entry = TableRowEntry(value: value)
        entry.header = AnyView(content)
        rows.append(entry)
    }
}

@MainActor @preconcurrency
public protocol DynamicTableRowContent: TableRowContent {
    associatedtype Data: RandomAccessCollection
    var data: Data { get }
}

extension TableForEachContent: DynamicTableRowContent {}
extension ForEach: DynamicTableRowContent where Content: TableRowContent {}

public struct ItemProviderTableRowModifier<Rows: TableRowContent>: TableRowContent {
    let rows: Rows
    let provider: (@MainActor () -> NSItemProvider?)?

    public func _tableRows(into output: inout [TableRowEntry<Rows.TableRowValue>]) {
        var entries: [TableRowEntry<Rows.TableRowValue>] = []
        rows._tableRows(into: &entries)
        let deliver: (@MainActor () -> AnyObject?)?
        if let provider {
            deliver = { provider() }
        } else {
            deliver = nil
        }
        for index in entries.indices { entries[index].dragItem = deliver }
        output.append(contentsOf: entries)
    }
}

extension ItemProviderTableRowModifier: DynamicTableRowContent where Rows: DynamicTableRowContent {
    public var data: Rows.Data { rows.data }
}

extension TableRowContent {
    public func itemProvider(_ action: (@MainActor () -> NSItemProvider?)?) -> ItemProviderTableRowModifier<Self> {
        ItemProviderTableRowModifier(rows: self, provider: action)
    }
}

public struct OnInsertTableRowModifier<Rows: DynamicTableRowContent>: DynamicTableRowContent {
    let rows: Rows
    let acceptedTypes: [String]
    let insert: (@MainActor (Int, [NSItemProvider]) -> Void)?
    public var data: Rows.Data { rows.data }

    public func _tableRows(into output: inout [TableRowEntry<Rows.TableRowValue>]) {
        var entries: [TableRowEntry<Rows.TableRowValue>] = []
        rows._tableRows(into: &entries)
        if let insert, !acceptedTypes.isEmpty {
            if entries.isEmpty { UnsupportedNotes.shared.add("Table onInsert: an empty table has no row drop target") }
            for index in entries.indices {
                entries[index].drop = (acceptedTypes, TableRowInsertion { insert(index, $0) })
            }
        }
        output.append(contentsOf: entries)
    }
}

@MainActor
private final class TableRowInsertion: _DropHandler {
    let perform: @MainActor ([NSItemProvider]) -> Void
    init(_ perform: @escaping @MainActor ([NSItemProvider]) -> Void) { self.perform = perform }
    func perform(providers: [AnyObject], location: CGPoint, types: [String]) -> Bool {
        let items = providers.compactMap { $0 as? NSItemProvider }
        guard !items.isEmpty else { return false }
        perform(items)
        return true
    }
    func targeted(_ targeted: Bool) {}
    func updated(location: CGPoint) {}
}

extension DynamicTableRowContent {
    #if canImport(UniformTypeIdentifiers)
    public func onInsert(of types: [UTType], perform: (@MainActor (Int, [NSItemProvider]) -> Void)?) -> OnInsertTableRowModifier<Self> {
        OnInsertTableRowModifier(rows: self, acceptedTypes: types.map(\.identifier), insert: perform)
    }
    #endif
}

extension Table {
    public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>,
                                               @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>])
    where Data.Element == Value {
        self.init(rows: Self.entries(TableOutlineGroupContent(data, children: children)),
                  columns: columns(), selection: nil, sort: nil)
    }

    public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>,
                                               selection: Binding<Value.ID?>,
                                               @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>])
    where Data.Element == Value {
        self.init(rows: Self.entries(TableOutlineGroupContent(data, children: children)),
                  columns: columns(), selection: .optional(selection), sort: nil)
    }

    public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>,
                                               selection: Binding<Set<Value.ID>>,
                                               @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>])
    where Data.Element == Value {
        self.init(rows: Self.entries(TableOutlineGroupContent(data, children: children)),
                  columns: columns(), selection: .multiple(selection), sort: nil)
    }

    public init<Data: RandomAccessCollection>(_ data: Data, columnCustomization: Binding<TableColumnCustomization<Value>>,
                                               @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>])
    where Data.Element == Value {
        self.init(data, columns: columns)
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Value.ID?>,
                                               columnCustomization: Binding<TableColumnCustomization<Value>>,
                                               @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>])
    where Data.Element == Value {
        self.init(data, selection: selection, columns: columns)
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Set<Value.ID>>,
                                               columnCustomization: Binding<TableColumnCustomization<Value>>,
                                               @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>])
    where Data.Element == Value {
        self.init(data, selection: selection, columns: columns)
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection, Sort: SortComparator>(
        _ data: Data, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>]
    ) where Data.Element == Value, Sort.Compared == Value {
        self.init(data, sortOrder: sortOrder, columns: columns)
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection, Sort: SortComparator>(
        _ data: Data, selection: Binding<Value.ID?>, sortOrder: Binding<[Sort]>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>]
    ) where Data.Element == Value, Sort.Compared == Value {
        self.init(data, selection: selection, sortOrder: sortOrder, columns: columns)
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection, Sort: SortComparator>(
        _ data: Data, selection: Binding<Set<Value.ID>>, sortOrder: Binding<[Sort]>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>]
    ) where Data.Element == Value, Sort.Compared == Value {
        self.init(data, selection: selection, sortOrder: sortOrder, columns: columns)
        customization = columnCustomization
    }

    public init<Rows: TableRowContent>(
        of valueType: Value.Type, columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>],
        @TableRowBuilder<Value> rows: () -> Rows
    ) where Rows.TableRowValue == Value {
        self.init(of: valueType, columns: columns, rows: rows)
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection>(
        _ data: Data,
        children: KeyPath<Value, Data?>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>]
    ) where Data.Element == Value {
        self.init(rows: Self.entries(TableOutlineGroupContent(data, children: children)),
                  columns: columns(), selection: nil, sort: nil)
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection>(
        _ data: Data,
        children: KeyPath<Value, Data?>,
        selection: Binding<Value.ID?>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>]
    ) where Data.Element == Value {
        self.init(rows: Self.entries(TableOutlineGroupContent(data, children: children)),
                  columns: columns(), selection: .optional(selection), sort: nil)
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection>(
        _ data: Data,
        children: KeyPath<Value, Data?>,
        selection: Binding<Set<Value.ID>>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>]
    ) where Data.Element == Value {
        self.init(rows: Self.entries(TableOutlineGroupContent(data, children: children)),
                  columns: columns(), selection: .multiple(selection), sort: nil)
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection, Sort: SortComparator>(
        _ data: Data,
        children: KeyPath<Value, Data?>,
        sortOrder: Binding<[Sort]>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>]
    ) where Data.Element == Value, Sort.Compared == Value {
        self.init(rows: Self.entries(TableOutlineGroupContent(data, children: children)),
                  columns: columns(), selection: nil, sort: TableSortState(sortOrder))
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection, Sort: SortComparator>(
        _ data: Data,
        children: KeyPath<Value, Data?>,
        selection: Binding<Value.ID?>,
        sortOrder: Binding<[Sort]>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>]
    ) where Data.Element == Value, Sort.Compared == Value {
        self.init(rows: Self.entries(TableOutlineGroupContent(data, children: children)),
                  columns: columns(), selection: .optional(selection), sort: TableSortState(sortOrder))
        customization = columnCustomization
    }

    public init<Data: RandomAccessCollection, Sort: SortComparator>(
        _ data: Data,
        children: KeyPath<Value, Data?>,
        selection: Binding<Set<Value.ID>>,
        sortOrder: Binding<[Sort]>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>]
    ) where Data.Element == Value, Sort.Compared == Value {
        self.init(rows: Self.entries(TableOutlineGroupContent(data, children: children)),
                  columns: columns(), selection: .multiple(selection), sort: TableSortState(sortOrder))
        customization = columnCustomization
    }

    public init<Rows: TableRowContent>(
        of valueType: Value.Type,
        selection: Binding<Value.ID?>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>],
        @TableRowBuilder<Value> rows: () -> Rows
    ) where Rows.TableRowValue == Value {
        self.init(of: valueType, selection: selection, columns: columns, rows: rows)
        customization = columnCustomization
    }

    public init<Rows: TableRowContent>(
        of valueType: Value.Type,
        selection: Binding<Set<Value.ID>>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>],
        @TableRowBuilder<Value> rows: () -> Rows
    ) where Rows.TableRowValue == Value {
        self.init(of: valueType, selection: selection, columns: columns, rows: rows)
        customization = columnCustomization
    }

    public init<Rows: TableRowContent, Sort: SortComparator>(
        of valueType: Value.Type,
        sortOrder: Binding<[Sort]>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>],
        @TableRowBuilder<Value> rows: () -> Rows
    ) where Rows.TableRowValue == Value, Sort.Compared == Value {
        self.init(of: valueType, sortOrder: sortOrder, columns: columns, rows: rows)
        customization = columnCustomization
    }

    public init<Rows: TableRowContent, Sort: SortComparator>(
        of valueType: Value.Type,
        selection: Binding<Value.ID?>,
        sortOrder: Binding<[Sort]>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>],
        @TableRowBuilder<Value> rows: () -> Rows
    ) where Rows.TableRowValue == Value, Sort.Compared == Value {
        self.init(of: valueType, selection: selection, sortOrder: sortOrder, columns: columns, rows: rows)
        customization = columnCustomization
    }

    public init<Rows: TableRowContent, Sort: SortComparator>(
        of valueType: Value.Type,
        selection: Binding<Set<Value.ID>>,
        sortOrder: Binding<[Sort]>,
        columnCustomization: Binding<TableColumnCustomization<Value>>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>],
        @TableRowBuilder<Value> rows: () -> Rows
    ) where Rows.TableRowValue == Value, Sort.Compared == Value {
        self.init(of: valueType, selection: selection, sortOrder: sortOrder, columns: columns, rows: rows)
        customization = columnCustomization
    }

    public init<Rows: TableRowContent, Sort: SortComparator>(
        sortOrder: Binding<[Sort]>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>],
        @TableRowBuilder<Value> rows: () -> Rows
    ) where Rows.TableRowValue == Value, Sort.Compared == Value {
        self.init(of: Value.self, sortOrder: sortOrder, columns: columns, rows: rows)
    }

    public init<Rows: TableRowContent, Sort: SortComparator>(
        selection: Binding<Value.ID?>,
        sortOrder: Binding<[Sort]>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>],
        @TableRowBuilder<Value> rows: () -> Rows
    ) where Rows.TableRowValue == Value, Sort.Compared == Value {
        self.init(of: Value.self, selection: selection, sortOrder: sortOrder, columns: columns, rows: rows)
    }

    public init<Rows: TableRowContent, Sort: SortComparator>(
        selection: Binding<Set<Value.ID>>,
        sortOrder: Binding<[Sort]>,
        @TableColumnBuilder<Value> columns: () -> [TableColumn<Value>],
        @TableRowBuilder<Value> rows: () -> Rows
    ) where Rows.TableRowValue == Value, Sort.Compared == Value {
        self.init(of: Value.self, selection: selection, sortOrder: sortOrder, columns: columns, rows: rows)
    }
}

extension TableColumn {
    public init(_ title: Text, value: KeyPath<RowValue, String> & Sendable, comparator: String.StandardComparator) {
        self.init(title: title, comparator: KeyPathComparator(value, comparator: comparator),
                  content: { AnyView(Text(verbatim: $0[keyPath: value])) })
    }

    public init(_ title: LocalizedStringKey, value: KeyPath<RowValue, String> & Sendable, comparator: String.StandardComparator) {
        self.init(Text(title), value: value, comparator: comparator)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, value: KeyPath<RowValue, String> & Sendable, comparator: String.StandardComparator) {
        self.init(Text(title), value: value, comparator: comparator)
    }
}
