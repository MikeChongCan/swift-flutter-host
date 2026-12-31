import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Keyed dynamic lists (if/else, Optional, .id, AnyView)

@MainActor
private final class KeyedListState<Key: Hashable> {
    var key: Key?
    var subgraph: Subgraph?
    var list: ViewList?
}

/// A list whose content is rebuilt (fresh subgraph → fresh state) whenever `key` changes.
@MainActor
func makeKeyedList<Key: Hashable>(
    inputs: _ViewListInputs,
    key: Attribute<Key>,
    component: @escaping @MainActor (Key) -> ViewListID.Component?,
    build: @escaping @MainActor (Key, _ViewListInputs) -> ViewList
) -> ViewList {
    let state = KeyedListState<Key>()
    let parent = inputs.subgraph
    parent.onDestroy { state.subgraph = nil }
    let attribute = Attribute<ViewList>(inputs.subgraph, isEqual: ViewList.isStructurallyEqual) {
        let current = key.value
        if state.key != current || state.list == nil {
            state.subgraph?.destroy()
            let subgraph = parent.makeChild()
            state.subgraph = subgraph
            state.key = current
            state.list = AnyAttribute.withoutDependencies { build(current, inputs.with(subgraph: subgraph)) }
        }
        return ViewList(nodes: [.nested(component(current), state.list!)])
    }
    attribute.setLabel("keyed list \(inputs.path)")
    var list = ViewList(nodes: [.dynamic(nil, attribute)])
    list.isKeyed = true
    return list
}

@MainActor
final class LastValue<Value> {
    var value: Value?
}

// MARK: - _ConditionalContent

public struct _ConditionalContent<TrueContent, FalseContent> {
    public enum Storage {
        case trueContent(TrueContent)
        case falseContent(FalseContent)
    }

    public let storage: Storage

    public init(storage: Storage) { self.storage = storage }
}

extension _ConditionalContent: View where TrueContent: View, FalseContent: View {
    public var body: Never { primitiveBody(Self.self) }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let isTrue = Attribute<Bool>(inputs.subgraph, isEqual: { $0 == $1 }) {
            if case .trueContent = view.attribute.value.storage { return true }
            return false
        }
        let list = makeKeyedList(inputs: inputs, key: isTrue, component: { .branch($0 ? 0 : 1) }) { _, inputs in
            // A lazy child can be read for the first time *after* a branch
            // change, while the parent is reconciling the old list. Keep the
            // selected value from the start, then refresh it on active reads.
            switch view.attribute.value.storage {
            case .trueContent(var last):
                let content = view.project(inputs) { conditional -> TrueContent in
                    if case .trueContent(let value) = conditional.storage { last = value }
                    return last
                }
                return TrueContent._makeViewList(view: content, inputs: inputs).list
            case .falseContent(var last):
                let content = view.project(inputs) { conditional -> FalseContent in
                    if case .falseContent(let value) = conditional.storage { last = value }
                    return last
                }
                return FalseContent._makeViewList(view: content, inputs: inputs).list
            }
        }
        return _ViewListOutputs(list: list)
    }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        inputs.makeUnary(list: _makeViewList(view: view, inputs: inputs.listInputs).list)
    }
}

// MARK: - Optional

extension Optional: View where Wrapped: View {
    public var body: Never { primitiveBody(Self.self) }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let isSome = Attribute<Bool>(inputs.subgraph, isEqual: { $0 == $1 }) { view.attribute.value != nil }
        let list = makeKeyedList(inputs: inputs, key: isSome, component: { _ in .branch(0) }) { isSome, inputs in
            guard isSome, var last = view.attribute.value else { return ViewList(nodes: []) }
            let content = view.project(inputs) { optional -> Wrapped in
                if let value = optional { last = value }
                return last
            }
            return Wrapped._makeViewList(view: content, inputs: inputs).list
        }
        return _ViewListOutputs(list: list)
    }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        inputs.makeUnary(list: _makeViewList(view: view, inputs: inputs.listInputs).list)
    }
}

// MARK: - .id(_:)

public struct IDView<Content: View, ID: Hashable>: View {
    let content: Content
    let id: ID

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let id = Attribute<ID>(inputs.subgraph, isEqual: { $0 == $1 }) { view.attribute.value.id }
        let list = makeKeyedList(inputs: inputs, key: id, component: { .explicit(AnyHashable($0)) }) { _, inputs in
            Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: inputs).list
        }
        return _ViewListOutputs(list: list)
    }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        inputs.makeUnary(list: _makeViewList(view: view, inputs: inputs.listInputs).list)
    }
}

extension View {
    public func id<ID: Hashable>(_ id: ID) -> IDView<Self, ID> { IDView(content: self, id: id) }
}

// MARK: - AnyView

@MainActor
class AnyViewStorageBase {
    nonisolated(unsafe) let type: any View.Type
    nonisolated init(type: any View.Type) { self.type = type }
    func makeViewList(view: _GraphValue<AnyView>, inputs: _ViewListInputs) -> ViewList { fatalError() }
    func isIdentical(to other: AnyViewStorageBase) -> Bool { false }
    /// The erased view.
    var anyView: any View { fatalError() }
}

@MainActor
final class AnyViewStorage<V: View>: AnyViewStorageBase {
    nonisolated(unsafe) let view: V
    nonisolated init(_ view: V) {
        self.view = view
        super.init(type: V.self)
    }

    override var anyView: any View { view }

    override func makeViewList(view: _GraphValue<AnyView>, inputs: _ViewListInputs) -> ViewList {
        var last = self.view
        let content = view.project(inputs) { any -> V in
            if let storage = any.storage as? AnyViewStorage<V> { last = storage.view }
            return last
        }
        return V._makeViewList(view: content, inputs: inputs).list
    }

    override func isIdentical(to other: AnyViewStorageBase) -> Bool {
        guard let other = other as? AnyViewStorage<V> else { return false }
        return GraphComparison.isIdentical(view, other.view)
    }
}

/// Type-erased view. Changing the wrapped *type* replaces the subtree (new identity); changing
/// only the value updates in place.
public struct AnyView: View {
    let storage: AnyViewStorageBase

    nonisolated public init<V: View>(_ view: V) {
        if let any = view as? AnyView {
            storage = any.storage
        } else {
            storage = AnyViewStorage(view)
        }
    }

    nonisolated public init<V: View>(erasing view: V) { self.init(view) }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let type = Attribute<ObjectIdentifier>(inputs.subgraph, isEqual: { $0 == $1 }) {
            ObjectIdentifier(view.attribute.value.storage.type)
        }
        let list = makeKeyedList(inputs: inputs, key: type, component: { .explicit(AnyHashable($0)) }) { _, inputs in
            let storage = AnyAttribute.withoutDependencies { view.attribute.value.storage }
            return storage.makeViewList(view: view, inputs: inputs)
        }
        return _ViewListOutputs(list: list)
    }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        inputs.makeUnary(list: _makeViewList(view: view, inputs: inputs.listInputs).list)
    }
}

extension AnyView: _GraphComparable {
    public nonisolated static func _isIdentical(_ lhs: AnyView, _ rhs: AnyView) -> Bool {
        _onMainActor { lhs.storage === rhs.storage || lhs.storage.isIdentical(to: rhs.storage) }
    }
}

// MARK: - ForEach

public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content> {
    public var data: Data
    public var content: (Data.Element) -> Content
    let identify: (Data.Element) -> ID
}

extension ForEach {
    /// For content protocols defined outside the core (charts, ...).
    public init(_unchecked data: Data, id: KeyPath<Data.Element, ID>, content: @escaping (Data.Element) -> Content) {
        self.data = data
        self.content = content
        self.identify = { $0[keyPath: id] }
    }
}

/// An element binding with its identity (`ForEach($items)`).
public struct _BoundElement<Element, ID: Hashable> {
    public let binding: Binding<Element>
    public let id: ID
}

extension ForEach where Content: View {
    /// `ForEach($items) { $item in ... }`: element bindings into a mutable collection.
    @MainActor
    public init<C: MutableCollection & RandomAccessCollection>(_ data: Binding<C>, @ViewBuilder content: @escaping (Binding<C.Element>) -> Content) where C.Element: Identifiable, Data == [_BoundElement<C.Element, C.Element.ID>], ID == C.Element.ID {
        self.init(data, id: \.id, content: content)
    }

    @MainActor
    public init<C: MutableCollection & RandomAccessCollection>(_ data: Binding<C>, id: KeyPath<C.Element, ID>, @ViewBuilder content: @escaping (Binding<C.Element>) -> Content) where Data == [_BoundElement<C.Element, ID>] {
        let elements = data.wrappedValue.enumerated().map { offset, element in
            _BoundElement(binding: data.element(at: offset, initial: element, id: id), id: element[keyPath: id])
        }
        self.init(_unchecked: elements, id: \.id, content: { content($0.binding) })
    }
}

extension ForEach: View where Content: View {
    // A Binding is a collection too. Prefer the overload that resolves a moving row by ID.
    @_disfavoredOverload public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) where Data.Element: Identifiable, ID == Data.Element.ID {
        self.data = data
        self.content = content
        self.identify = { $0.id }
    }

    @_disfavoredOverload public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) {
        self.data = data
        self.content = content
        self.identify = { $0[keyPath: id] }
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        if Data.self is any EditableListData.Type {
            return _DeletableForEach<Data, ID, Content>._makeViewList(
                view: view.project(inputs) { $0.editableRows }, inputs: inputs)
        }
        return makeViewList(view: view, inputs: inputs, recordsOffsets: false)
    }

    @MainActor static func makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs, recordsOffsets: Bool) -> _ViewListOutputs {
        // ForEach(subviews:) / ForEach(sections:): the graph resolves the data itself.
        if Data.self is _GraphResolvedForEachData.Type {
            let make = AnyAttribute.withoutDependencies { (view.attribute.value.data as! _GraphResolvedForEachData)._make }
            return make(inputs)
        }
        let state = ForEachState<Data, ID>()
        let parent = inputs.subgraph
        let inputs = inputs.with(path: "ForEach")
        let offsets = recordsOffsets ? Attribute<[ID: Int]>(parent, value: [:], isEqual: { $0 == $1 }) : nil
        /// An element's list, its attributes in `subgraph`.
        func build(_ id: ID, _ subgraph: Subgraph) -> ViewList {
            let item = Attribute<Content>(subgraph)
            item.setLabel("ForEach item \(id)")
            item.setRule { [unowned item] in
                let forEach = view.attribute.value
                let data = forEach.data
                // The index is the list's last pass: an item can update before the list does, from data that
                // changed under it (fewer elements), so the position is checked and looked up again if stale.
                var position = state.index[id]
                if let stale = position, !(stale >= data.startIndex && stale < data.endIndex && forEach.identify(data[stale]) == id) {
                    position = data.firstIndex { forEach.identify($0) == id }
                }
                guard let position else { return item.peekValue! }
                return observingChanges(invalidating: item) { forEach.content(data[position]) }
            }
            let content = Content._makeViewList(view: _GraphValue(item), inputs: inputs.with(subgraph: subgraph).with(path: "#\(id)")).list
            // ForEach tags its elements with their id unless they carry an explicit tag.
            let tag = Attribute<AnyHashable?>(subgraph, value: AnyHashable(id))
            let offset = offsets.map { offsets in
                Attribute<Int?>(subgraph, isEqual: { $0 == $1 }) { offsets.value[id] }
            }
            return content.mapElements(in: subgraph) { element in
                var copy = element
                if copy.traits[TagTraitKey.self] == nil { copy.traits[TagTraitKey.self] = tag }
                if let offset { copy.traits[DeleteIndexTraitKey.self] = offset }
                return copy
            }
        }
        let source = ForEachElementSource(parent: parent, build: build)
        // The elements know what makes them, which knows the state they're in.
        parent.onDestroy { state.letGoOfAll() }
        let attribute = Attribute<ViewList>(inputs.subgraph, isEqual: ViewList.isStructurallyEqual) {
            let forEach = view.attribute.value
            let data = forEach.data
            var ids = data.map(forEach.identify)
            if let list = state.unchangedArray(ids) { return list }
            var index = [ID: Data.Index](minimumCapacity: ids.count)
            var newOffsets: [ID: Int] = [:]
            if offsets != nil { newOffsets.reserveCapacity(ids.count) }
            // Advance the collection index directly. Compact duplicate IDs
            // in place, keeping the first occurrence and its original offset.
            var position = data.startIndex
            var kept = 0
            for offset in ids.indices {
                defer { data.formIndex(after: &position) }
                let id = ids[offset]
                if let first = index.updateValue(position, forKey: id) {
                    index[id] = first
                    runtimeWarning("ForEach: the ID \(id) occurs multiple times within the collection, this will give undefined results!")
                    continue
                }
                if offsets != nil { newOffsets[id] = offset }
                if kept != offset { ids[kept] = id }
                kept += 1
            }
            if kept != ids.count { ids.removeSubrange(kept...) }
            state.index = index
            offsets?.setSourceValueDuringUpdate(newOffsets)
            AnyAttribute.withoutDependencies {
                for id in ids {
                    if let count = state.staticCount, count > 1 { break }
                    if state.elements[id] != nil { continue }
                    if let count = state.staticCount, count > 0 {
                        state.elements[id] = ForEachElement(id: id, source: source, state: state)
                        continue
                    }
                    let subgraph = parent.makeChild()
                    let list = build(id, subgraph)
                    if state.staticCount == nil {
                        state.staticCount = list.staticSingleElement != nil ? 1 : list.tupleRows?.count ?? 0
                    }
                    state.elements[id] = ForEachElement(id: id, source: source, state: state, subgraph: subgraph, list: list)
                }
                if state.staticCount ?? 0 > 1 || state.elements.count != ids.count {
                    for (id, element) in state.elements where index[id] == nil {
                        element.subgraph?.destroy()
                        element.isRemoved = true
                        state.elements[id] = nil
                    }
                }
            }
            return ViewList(nodes: state.nodes(ids, source: source))
        }
        attribute.setLabel("ForEach \(inputs.path)")
        return _ViewListOutputs(list: ViewList(nodes: [.dynamic(nil, attribute)]))
    }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        inputs.makeUnary(list: _makeViewList(view: view, inputs: inputs.listInputs).list)
    }
}

extension ForEach where Data == Range<Int>, ID == Int, Content: View {
    public init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Content) {
        self.data = data
        self.content = content
        self.identify = { $0 }
    }
}

@MainActor
private final class ForEachState<Data: RandomAccessCollection, ID: Hashable> {
    var index: [ID: Data.Index] = [:]
    var elements: [ID: ForEachElement<Data, ID>] = [:]
    /// Nil until the first item, zero for content with a variable shape.
    var staticCount: Int?
    /// Made elements a lazy container let go of, the oldest first: the last ones are kept for scrolling back.
    private var idle: [ForEachElement<Data, ID>] = []
    private static var idleLimit: Int { 128 }
    private var nodeIDs: [ID] = []
    private var nodes: [ViewList.Node] = []

    private var arrayCount: Int?

    /// Array positions are fixed by order. Read every ID again, but avoid
    /// hashing the entire array and rebuilding the same index on value edits.
    /// The previous count includes duplicates, which leave gaps in the index.
    func unchangedArray(_ ids: [ID]) -> ViewList? {
        guard Data.self == [Data.Element].self else { return nil }
        defer { arrayCount = ids.count }
        guard arrayCount == ids.count && nodeIDs == ids else { return nil }
        return ViewList(nodes: nodes)
    }

    /// The elements in order; what a list that only grew already had is kept.
    func nodes(_ ids: [ID], source: ForEachElementSource<ID>) -> [ViewList.Node] {
        if let width = staticCount, width > 1 {
            if nodeIDs == ids { return nodes }
            nodeIDs = ids
            guard !ids.isEmpty else {
                nodes = []
                return nodes
            }
            let rows = FixedViewRows(count: ids.count, width: width, id: { AnyHashable(ids[$0]) }) { [self] offset in
                let id = ids[offset]
                if let element = elements[id] { return element.list }
                let element = ForEachElement(id: id, source: source, state: self)
                if index[id] != nil { elements[id] = element } else { element.isRemoved = true }
                return element.list
            }
            nodes = [.fixed(rows)]
            return nodes
        }
        let kept = ids.starts(with: nodeIDs) ? nodeIDs.count : 0
        if kept == 0 { nodes.removeAll(keepingCapacity: true) }
        nodes.reserveCapacity(ids.count)
        for id in ids[kept...] { nodes.append(.nested(.explicit(AnyHashable(id)), elements[id]!.list)) }
        nodeIDs = ids
        return nodes
    }

    func letGoOfAll() {
        elements = [:]
        nodes = []
        nodeIDs = []
        idle = []
    }

    /// The element's views are gone. Beyond the last few such elements their attributes go too, unless they hold state.
    func rest(_ element: ForEachElement<Data, ID>) {
        guard element.mayLetGo, element.subgraph?.holdsState == false else { return }
        idle.append(element)
        guard idle.count > Self.idleLimit * 2 else { return }
        for element in idle.prefix(Self.idleLimit) where element.mayLetGo {
            element.subgraph?.destroy()
            element.subgraph = nil
            element.rows = nil
            element.letGo()
        }
        idle.removeFirst(Self.idleLimit)
    }
}

/// What makes a `ForEach`'s elements, shared by all of them.
@MainActor
private final class ForEachElementSource<ID> {
    let parent: Subgraph
    let build: @MainActor (ID, Subgraph) -> ViewList

    init(parent: Subgraph, build: @escaping @MainActor (ID, Subgraph) -> ViewList) {
        self.parent = parent
        self.build = build
    }
}

private extension ViewList {
    /// Only plain tuple slots. A section, a conditional or nested content can contribute different rows for every item.
    @MainActor var tupleRows: [ViewListElement]? {
        guard nodes.count > 1 else { return nil }
        var rows: [ViewListElement] = []
        for (slot, node) in nodes.enumerated() {
            guard case .nested(.index(let index)?, let child) = node, index == slot,
                  child.nodes.count == 1, case .element(let row) = child.nodes[0],
                  row.deferred == nil, row.traits[ListElementRoleKey.self] == nil else { return nil }
            rows.append(row)
        }
        return rows
    }
}

private final class ForEachElement<Data: RandomAccessCollection, ID: Hashable>: DeferredViewListElement {
    private let id: ID
    private let source: ForEachElementSource<ID>
    private weak var state: ForEachState<Data, ID>?
    /// nil while a deferred element isn't made
    var subgraph: Subgraph?
    /// Made at once (not deferred)
    private let made: ViewList?
    /// No longer in the data
    var isRemoved = false

    init(id: ID, source: ForEachElementSource<ID>, state: ForEachState<Data, ID>, subgraph: Subgraph? = nil, list: ViewList? = nil) {
        self.id = id
        self.source = source
        self.state = state
        self.subgraph = subgraph
        self.made = list
    }

    var rows: [ViewListElement]?

    var list: ViewList {
        if let made { return made }
        let first = ViewListElement(self)
        guard let count = state?.staticCount, count > 1 else { return ViewList(element: first) }
        return ViewList(nodes: (0..<count).map { index in
            // The mapped child holds a use of the item while it is visible, even when the first row scrolls off.
            let row = index == 0 ? first : first.mapped { [self] _ in
                guard let rows, rows.indices.contains(index) else {
                    runtimeWarning("ForEach: the static content changed its number of rows")
                    return ViewListElement { $0.makeUnary(list: ViewList(nodes: [])) }
                }
                return rows[index]
            }
            return .nested(.index(index), ViewList(element: row))
        })
    }

    var mayLetGo: Bool { !isRemoved && !isInUse }

    override func build() -> ViewListElement {
        let subgraph = source.parent.makeChild()
        // A container still holding a list from before the element went: what it makes is gone from the start.
        if isRemoved { subgraph.destroy() } else { self.subgraph = subgraph }
        let list = source.build(id, subgraph)
        if let row = list.staticSingleElement { return row }
        if let children = list.tupleRows, children.count == state?.staticCount {
            rows = children
            return children[0]
        }
        return ViewListElement { $0.makeUnary(list: list) }
    }

    override func rest() { state?.rest(self) }
}
