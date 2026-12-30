import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@MainActor @preconcurrency
public protocol TableColumnContent<TableRowValue, TableColumnSortComparator> {
    associatedtype TableRowValue
    associatedtype TableColumnSortComparator: SortComparator where TableColumnSortComparator.Compared == TableRowValue
    associatedtype TableColumnBody: TableColumnContent where TableColumnBody.TableRowValue == TableRowValue
    @TableColumnBuilder<TableRowValue> var tableColumnBody: TableColumnBody { get }
    func _tableColumns(into columns: inout [TableColumn<TableRowValue>])
}

extension TableColumnContent {
    public func _tableColumns(into columns: inout [TableColumn<TableRowValue>]) { tableColumnBody._tableColumns(into: &columns) }

    func tableColumns() -> [TableColumn<TableRowValue>] {
        var columns: [TableColumn<TableRowValue>] = []
        _tableColumns(into: &columns)
        return columns
    }

    public func alignment(_ alignment: TableColumnAlignment) -> [TableColumn<TableRowValue>] {
        tableColumns().map { $0.alignment(alignment) }
    }

    public func defaultVisibility(_ visibility: Visibility) -> [TableColumn<TableRowValue>] {
        tableColumns().map { $0.defaultVisibility(visibility) }
    }

    public func customizationID(_ id: String) -> [TableColumn<TableRowValue>] {
        tableColumns().map { $0.customizationID(id) }
    }

    public func disabledCustomizationBehavior(_ behavior: TableColumnCustomizationBehavior) -> [TableColumn<TableRowValue>] {
        tableColumns().map { $0.disabledCustomizationBehavior(behavior) }
    }
}

public typealias TupleTableColumnContent<RowValue> = [TableColumn<RowValue>]

extension Array: TableColumnContent where Element: TableColumnContent {
    public typealias TableRowValue = Element.TableRowValue
    public typealias TableColumnSortComparator = Element.TableColumnSortComparator
    public var tableColumnBody: TupleTableColumnContent<TableRowValue> { return tableColumns() }
    public func _tableColumns(into columns: inout [TableColumn<TableRowValue>]) {
        for element in self { element._tableColumns(into: &columns) }
    }
}

extension TableColumn: TableColumnContent {
    public typealias TableColumnSortComparator = KeyPathComparator<RowValue>
    public var tableColumnBody: TupleTableColumnContent<RowValue> { return [self] }
    public func _tableColumns(into columns: inout [Self]) { columns.append(self) }
}

extension TableColumnForEach: TableColumnContent {
    public typealias TableColumnSortComparator = KeyPathComparator<RowValue>
    public var tableColumnBody: TupleTableColumnContent<RowValue> { return columns }
    public func _tableColumns(into columns: inout [TableColumn<RowValue>]) { columns.append(contentsOf: self.columns) }
}

extension Group: TableColumnContent where Content: TableColumnContent {
    public typealias TableRowValue = Content.TableRowValue
    public typealias TableColumnSortComparator = Content.TableColumnSortComparator
    public init(@TableColumnBuilder<TableRowValue> content: () -> Content) { self.content = content() }
    public var tableColumnBody: TupleTableColumnContent<TableRowValue> { return content.tableColumns() }
    public func _tableColumns(into columns: inout [TableColumn<TableRowValue>]) { content._tableColumns(into: &columns) }
}

public struct TableColumnAlignment: Hashable, Sendable {
    private enum Placement: Hashable, Sendable { case automatic, leading, center, trailing, numeric }
    private let placement: Placement
    private var numberingSystem: Locale.NumberingSystem?
    private init(_ placement: Placement) { self.placement = placement }

    public static let automatic = Self(.automatic)
    public static let leading = Self(.leading)
    public static let center = Self(.center)
    public static let trailing = Self(.trailing)
    public static let numeric = Self(.numeric)
    public static func numeric(_ numberingSystem: Locale.NumberingSystem) -> Self {
        var alignment = Self.numeric
        alignment.numberingSystem = numberingSystem
        return alignment
    }

    var alignment: Alignment {
        switch placement {
        case .automatic, .leading: .leading
        case .center: .center
        case .trailing, .numeric: .trailing
        }
    }

    var usesTabularNumbers: Bool { placement == .numeric }
    var specifiesNumberingSystem: Bool { numberingSystem != nil }
}

public struct TableColumnCustomizationBehavior: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }
    public static let reorder = Self(rawValue: 1 << 0)
    public static let resize = Self(rawValue: 1 << 1)
    public static let visibility = Self(rawValue: 1 << 2)
    public static let all: Self = [.reorder, .resize, .visibility]
}

public struct TableColumnCustomization<RowValue: Identifiable>: Codable, Equatable, Sendable {
    private var visibility: [String: String] = [:]
    var order: [String] = []
    var widths: [String: Double] = [:]

    public init() {}
    public subscript(visibility id: String) -> Visibility {
        get { switch visibility[id] { case "hidden": .hidden; case "visible": .visible; default: .automatic } }
        set {
            switch newValue {
            case .automatic: visibility[id] = nil
            case .hidden: visibility[id] = "hidden"
            case .visible: visibility[id] = "visible"
            }
        }
    }
    public mutating func resetOrder() { order.removeAll() }

    @MainActor
    func apply(to columns: [TableColumn<RowValue>]) -> [TableColumn<RowValue>] {
        func canMove(_ column: TableColumn<RowValue>) -> Bool {
            column.customizationIdentifier != nil && !column.lockedCustomization.contains(.reorder)
        }
        let ranked = columns.enumerated().filter { canMove($0.element) }.sorted { lhs, rhs in
            let left = lhs.element.customizationIdentifier.flatMap { order.firstIndex(of: $0) } ?? order.count + lhs.offset
            let right = rhs.element.customizationIdentifier.flatMap { order.firstIndex(of: $0) } ?? order.count + rhs.offset
            return left < right
        }
        var reordered = ranked.map(\.element).makeIterator()
        return columns.compactMap { natural -> TableColumn<RowValue>? in
            let column = canMove(natural) ? (reordered.next() ?? natural) : natural
            guard let id = column.customizationIdentifier else { return column.initialVisibility == .hidden ? nil : column }
            let override = self[visibility: id]
            let visibility = override == .automatic ? column.initialVisibility : override
            guard visibility != .hidden else { return nil }
            guard let width = widths[id], width.isFinite, width > 0 else { return column }
            return column.width(CGFloat(width))
        }
    }

    mutating func move(_ id: String, by distance: Int, in identifiers: [String]) {
        let known = order.filter { identifiers.contains($0) }
        var current = known + identifiers.filter { !known.contains($0) }
        guard let index = current.firstIndex(of: id), current.indices.contains(index + distance) else { return }
        current.swapAt(index, index + distance)
        order = current
    }
}

public struct TableStyleConfiguration: View {
    public let content: _StyleContent
    init(content: some View) { self.content = _StyleContent(content) }
    public var body: some View { content }
}
