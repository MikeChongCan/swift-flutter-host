import Foundation

/// Edits a list can perform directly on a collection binding.
public struct EditActions<Data>: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static var all: Self {
        var result: Self = []
        if Data.self is any RangeReplaceableCollection.Type { result.insert(Self(rawValue: 1)) }
        if Data.self is any MutableCollection.Type { result.insert(Self(rawValue: 2)) }
        return result
    }
}

extension EditActions where Data: RangeReplaceableCollection {
    public static var delete: Self { Self(rawValue: 1) }
}

extension EditActions where Data: MutableCollection {
    public static var move: Self { Self(rawValue: 2) }
}

protocol EditableListData {
    var deleteAction: ((IndexSet) -> Void)? { get }
    var moveAction: ((IndexSet, Int) -> Void)? { get }
}

/// Presents identifiers and indices without allocating an element binding for
/// every row. Only rows requested by the enclosing container need one.
public struct IndexedIdentifierCollection<Base: Collection, ID: Hashable>: Collection, EditableListData {
    public struct Element {
        let index: Base.Index
        let id: ID
    }

    let base: Base
    let key: KeyPath<Base.Element, ID>
    let deleteAction: ((IndexSet) -> Void)?
    let moveAction: ((IndexSet, Int) -> Void)?

    public var startIndex: Base.Index { base.startIndex }
    public var endIndex: Base.Index { base.endIndex }
    public func index(after index: Base.Index) -> Base.Index { base.index(after: index) }
    public func index(_ index: Base.Index, offsetBy distance: Int) -> Base.Index { base.index(index, offsetBy: distance) }
    public func distance(from start: Base.Index, to end: Base.Index) -> Int { base.distance(from: start, to: end) }
    public subscript(position: Base.Index) -> Element { Element(index: position, id: base[position][keyPath: key]) }
}

extension IndexedIdentifierCollection: BidirectionalCollection where Base: BidirectionalCollection {
    public func index(before index: Base.Index) -> Base.Index { base.index(before: index) }
}

extension IndexedIdentifierCollection: RandomAccessCollection where Base: RandomAccessCollection {}

/// Keep row traits such as swipe actions and disabled edits on the list's
/// direct children, including when the row builder returns siblings.
public struct EditableCollectionContent<Content: View, Data>: View {
    let content: Content
    public var body: Content { content }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: inputs)
    }
}

@MainActor
extension Binding where Value: MutableCollection & RandomAccessCollection {
    /// A field can outlive its old index while a row is moving or animating
    /// out. A removed row reads its last value and cannot edit its successor.
    func element<ID: Hashable>(at offset: Int, initial: Value.Element, id: KeyPath<Value.Element, ID>) -> Binding<Value.Element> {
        let identity = initial[keyPath: id]
        let last = LastValueBox(initial)
        func position(in values: Value) -> Value.Index? {
            if offset < values.count {
                let index = values.index(values.startIndex, offsetBy: offset)
                if values[index][keyPath: id] == identity { return index }
            }
            return values.firstIndex { $0[keyPath: id] == identity }
        }
        return Binding<Value.Element>(get: {
            let values = wrappedValue
            if let index = position(in: values) { last.value = values[index] }
            return last.value
        }, set: { element, transaction in
            var values = wrappedValue
            guard let index = position(in: values) else { return }
            values[index] = element
            last.value = element
            self.transaction(transaction).wrappedValue = values
        }).transaction(transaction)
    }
}

@MainActor
extension ForEach where Content: View {
    public init<C: MutableCollection & RandomAccessCollection, Row: View>(
        _ data: Binding<C>, editActions: EditActions<C>,
        @ViewBuilder content: @escaping (Binding<C.Element>) -> Row
    ) where C.Element: Identifiable, C.Index: Hashable, ID == C.Element.ID,
            Data == IndexedIdentifierCollection<C, ID>, Content == EditableCollectionContent<Row, C> {
        self.init(data, id: \.id, editActions: editActions, content: content)
    }

    public init<C: MutableCollection & RandomAccessCollection, Row: View>(
        _ data: Binding<C>, id: KeyPath<C.Element, ID>, editActions: EditActions<C>,
        @ViewBuilder content: @escaping (Binding<C.Element>) -> Row
    ) where C.Index: Hashable, Data == IndexedIdentifierCollection<C, ID>, Content == EditableCollectionContent<Row, C> {
        let snapshot = data.wrappedValue
        var delete: ((IndexSet) -> Void)?
        if editActions.contains(EditActions(rawValue: 1)) {
            if C.self is any RangeReplaceableCollection.Type {
                delete = { offsets in
                    guard var values = data.wrappedValue as? any RangeReplaceableCollection & MutableCollection else { return }
                    values.remove(atOffsets: offsets)
                    if let edited = values as? C { data.wrappedValue = edited }
                }
            } else {
                UnsupportedNotes.shared.add("EditActions.delete requires a range-replaceable collection")
            }
        }
        var move: ((IndexSet, Int) -> Void)?
        if editActions.contains(.move) {
            move = { data.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
        }
        let source = Data(base: snapshot, key: id, deleteAction: delete, moveAction: move)
        self.init(source, id: \.id) { element in
            let offset = snapshot.distance(from: snapshot.startIndex, to: element.index)
            let field = data.element(at: offset, initial: snapshot[element.index], id: id)
            Content(content: content(field))
        }
    }

    var editableRows: _DeletableForEach<Data, ID, Content> {
        let handlers = data as? any EditableListData
        return _DeletableForEach(base: self, action: handlers?.deleteAction, moveAction: handlers?.moveAction)
    }
}

extension List where SelectionValue == Never {
    public init<Data: MutableCollection & RandomAccessCollection, Row: View>(
        _ data: Binding<Data>, editActions: EditActions<Data> = [],
        @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> Row
    ) where Data.Element: Identifiable, Data.Index: Hashable,
            Content == ForEach<IndexedIdentifierCollection<Data, Data.Element.ID>, Data.Element.ID, EditableCollectionContent<Row, Data>> {
        self.init(data, id: \.id, editActions: editActions, rowContent: rowContent)
    }

    public init<Data: MutableCollection & RandomAccessCollection, ID: Hashable, Row: View>(
        _ data: Binding<Data>, id: KeyPath<Data.Element, ID>, editActions: EditActions<Data> = [],
        @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> Row
    ) where Data.Index: Hashable,
            Content == ForEach<IndexedIdentifierCollection<Data, ID>, ID, EditableCollectionContent<Row, Data>> {
        self.init { ForEach(data, id: id, editActions: editActions, content: rowContent) }
    }
}

extension List {
    @_disfavoredOverload public init<Data: MutableCollection & RandomAccessCollection, Row: View>(
        _ data: Binding<Data>, editActions: EditActions<Data> = [], selection: Binding<SelectionValue>,
        @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> Row
    ) where Data.Element: Identifiable, Data.Index: Hashable,
            Content == ForEach<IndexedIdentifierCollection<Data, Data.Element.ID>, Data.Element.ID, EditableCollectionContent<Row, Data>> {
        self.init(selection: selection) { ForEach(data, id: \.id, editActions: editActions, content: rowContent) }
    }

    @_disfavoredOverload public init<Data: MutableCollection & RandomAccessCollection, ID: Hashable, Row: View>(
        _ data: Binding<Data>, id: KeyPath<Data.Element, ID>, editActions: EditActions<Data> = [], selection: Binding<SelectionValue>,
        @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> Row
    ) where Data.Index: Hashable,
            Content == ForEach<IndexedIdentifierCollection<Data, ID>, ID, EditableCollectionContent<Row, Data>> {
        self.init(selection: selection) { ForEach(data, id: id, editActions: editActions, content: rowContent) }
    }

    public init<Data: MutableCollection & RandomAccessCollection, Row: View>(
        _ data: Binding<Data>, editActions: EditActions<Data> = [], selection: Binding<Set<SelectionValue>>,
        @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> Row
    ) where Data.Element: Identifiable, Data.Index: Hashable,
            Content == ForEach<IndexedIdentifierCollection<Data, Data.Element.ID>, Data.Element.ID, EditableCollectionContent<Row, Data>> {
        self.init(selection: selection) { ForEach(data, id: \.id, editActions: editActions, content: rowContent) }
    }

    public init<Data: MutableCollection & RandomAccessCollection, ID: Hashable, Row: View>(
        _ data: Binding<Data>, id: KeyPath<Data.Element, ID>, editActions: EditActions<Data> = [], selection: Binding<Set<SelectionValue>>,
        @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> Row
    ) where Data.Index: Hashable,
            Content == ForEach<IndexedIdentifierCollection<Data, ID>, ID, EditableCollectionContent<Row, Data>> {
        self.init(selection: selection) { ForEach(data, id: id, editActions: editActions, content: rowContent) }
    }
}
