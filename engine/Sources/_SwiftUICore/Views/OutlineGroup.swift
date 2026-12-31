/// The children of a disclosure, erased at the recursive edge of the tree.
/// Forward the list entry point too, so children become individual list rows.
public struct OutlineSubgroupChildren: View {
    fileprivate let content: AnyView

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        AnyView._makeView(view: view.project(inputs) { $0.content }, inputs: inputs)
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        AnyView._makeViewList(view: view.project(inputs) { $0.content }, inputs: inputs)
    }
}

/// A hierarchy can start with a single root or a collection. A nil child
/// collection means a leaf. An empty collection is still a branch.
@MainActor
public struct OutlineGroup<Data: RandomAccessCollection, ID: Hashable, Parent, Leaf, Subgroup> {
    typealias Level = AnyRandomAccessCollection<Data.Element>
    let roots: () -> Level
    let identify: (Data.Element) -> ID
    let children: (Data.Element) -> Level?
    let content: (Data.Element) -> Leaf

    init(roots: @escaping () -> Level, id: KeyPath<Data.Element, ID>,
         children: KeyPath<Data.Element, Data?>, content: @escaping (Data.Element) -> Leaf) {
        self.init(roots: roots, identify: { $0[keyPath: id] },
                  children: { $0[keyPath: children].map(Level.init) }, content: content)
    }

    private init(roots: @escaping () -> Level, identify: @escaping (Data.Element) -> ID,
                 children: @escaping (Data.Element) -> Level?, content: @escaping (Data.Element) -> Leaf) {
        self.roots = roots
        self.identify = identify
        self.children = children
        self.content = content
    }
}

extension OutlineGroup: View where Leaf: View, Parent == Leaf, Subgroup == DisclosureGroup<Leaf, OutlineSubgroupChildren> {
    public var body: some View {
        _OutlineRowsOrStack(content: ForEach(data: roots(), content: row, identify: identify))
    }

    @ViewBuilder private func row(_ value: Data.Element) -> some View {
        if let nested = children(value) {
            DisclosureGroup {
                OutlineSubgroupChildren(content: AnyView(Self(roots: { nested }, identify: identify,
                                                              children: children, content: content)))
            } label: {
                content(value)
            }
        } else {
            content(value)
        }
    }

    public init(_ data: Data, children: KeyPath<Data.Element, Data?>,
                @ViewBuilder content: @escaping (Data.Element) -> Leaf)
    where Data.Element: Identifiable, ID == Data.Element.ID {
        self.init(data, id: \.id, children: children, content: content)
    }

    public init<Node>(_ root: Node, children: KeyPath<Node, Data?>,
                @ViewBuilder content: @escaping (Node) -> Leaf)
    where Node == Data.Element, Node: Identifiable, ID == Node.ID {
        self.init(root, id: \.id, children: children, content: content)
    }

    public init(_ data: Data, id: KeyPath<Data.Element, ID>, children: KeyPath<Data.Element, Data?>,
                @ViewBuilder content: @escaping (Data.Element) -> Leaf) {
        self.init(roots: { Level(data) }, id: id, children: children, content: content)
    }

    public init<Node>(_ root: Node, id: KeyPath<Node, ID>, children: KeyPath<Node, Data?>,
                @ViewBuilder content: @escaping (Node) -> Leaf) where Node == Data.Element {
        self.init(roots: { Level(CollectionOfOne(root)) }, id: id, children: children, content: content)
    }

    public init<C: MutableCollection & RandomAccessCollection>(
        _ data: Binding<C>, children: WritableKeyPath<C.Element, C?>,
        @ViewBuilder content: @escaping (Binding<C.Element>) -> Leaf
    ) where Data == Binding<C>, C.Element: Identifiable, ID == C.Element.ID {
        self.init(data, id: \.id, children: children, content: content)
    }

    public init<C: MutableCollection & RandomAccessCollection, Node>(
        _ root: Binding<Node>, children: WritableKeyPath<Node, C?>,
        @ViewBuilder content: @escaping (Binding<Node>) -> Leaf
    ) where Node == C.Element, Data == Binding<C>, Node: Identifiable, ID == Node.ID {
        self.init(root, id: \.id, children: children, content: content)
    }

    public init<C: MutableCollection & RandomAccessCollection>(
        _ data: Binding<C>, id: KeyPath<C.Element, ID>, children: WritableKeyPath<C.Element, C?>,
        @ViewBuilder content: @escaping (Binding<C.Element>) -> Leaf
    ) where Data == Binding<C> {
        self.init(bound: { Self.level(data, id: id) }, id: id, children: children, content: content)
    }

    public init<C: MutableCollection & RandomAccessCollection, Node>(
        _ root: Binding<Node>, id: KeyPath<Node, ID>, children: WritableKeyPath<Node, C?>,
        @ViewBuilder content: @escaping (Binding<Node>) -> Leaf
    ) where Node == C.Element, Data == Binding<C> {
        self.init(bound: { Level(CollectionOfOne(root)) }, id: id, children: children, content: content)
    }

    private init<C: MutableCollection & RandomAccessCollection>(
        bound: @escaping () -> Level, id: KeyPath<C.Element, ID>, children: WritableKeyPath<C.Element, C?>,
        content: @escaping (Binding<C.Element>) -> Leaf
    ) where Data == Binding<C> {
        self.init(roots: bound, identify: { $0.wrappedValue[keyPath: id] }, children: { parent in
            let branch = parent[dynamicMember: children]
            guard let initial = branch.wrappedValue else { return nil }
            // A child editor can still be committing while its parent
            // changes to a leaf. Never create the removed branch again.
            let live = Binding<C>(get: { branch.wrappedValue ?? initial }, set: { value, transaction in
                guard branch.wrappedValue != nil else { return }
                branch.transaction(transaction).wrappedValue = value
            }).transaction(branch.transaction)
            return Self.level(live, id: id)
        }, content: content)
    }

    private static func level<C: MutableCollection & RandomAccessCollection>(
        _ data: Binding<C>, id: KeyPath<C.Element, ID>
    ) -> Level where Data == Binding<C> {
        let snapshot = data.wrappedValue
        return Level(snapshot.indices.lazy.map { index in
            let offset = snapshot.distance(from: snapshot.startIndex, to: index)
            return data.element(at: offset, initial: snapshot[index], id: id)
        })
    }
}

extension OutlineGroup {
    public init<Node: Identifiable>(_ data: Data, children: KeyPath<Node, Data?>)
    where Node == Data.Element, ID == Node.ID, Parent == TableRow<Node>, Leaf == Parent, Subgroup == Parent {
        self.init(roots: { Level(data) }, id: \.id, children: children, content: TableRow.init)
    }

    public init<Node: Identifiable>(_ root: Node, children: KeyPath<Node, Data?>)
    where Node == Data.Element, ID == Node.ID, Parent == TableRow<Node>, Leaf == Parent, Subgroup == Parent {
        self.init(roots: { Level(CollectionOfOne(root)) }, id: \.id, children: children, content: TableRow.init)
    }
}

extension OutlineGroup: TableRowContent where Data.Element: Identifiable, ID == Data.Element.ID,
    Leaf: TableRowContent, Leaf.TableRowValue == Data.Element, Parent == Leaf, Subgroup == Leaf {
    public typealias TableRowValue = Data.Element

    public init(_ data: Data, children: KeyPath<Data.Element, Data?>,
                @TableRowBuilder<Data.Element> content: @escaping (Data.Element) -> Leaf) {
        self.init(data, id: \.id, children: children, content: content)
    }

    public init<Node>(_ root: Node, children: KeyPath<Node, Data?>,
                      @TableRowBuilder<Node> content: @escaping (Node) -> Leaf) where Node == Data.Element {
        self.init(root, id: \.id, children: children, content: content)
    }

    public init(_ data: Data, id: KeyPath<Data.Element, ID>, children: KeyPath<Data.Element, Data?>,
                @TableRowBuilder<Data.Element> content: @escaping (Data.Element) -> Leaf) {
        self.init(roots: { Level(data) }, id: id, children: children, content: content)
    }

    public init<Node>(_ root: Node, id: KeyPath<Node, ID>, children: KeyPath<Node, Data?>,
                      @TableRowBuilder<Node> content: @escaping (Node) -> Leaf) where Node == Data.Element {
        self.init(roots: { Level(CollectionOfOne(root)) }, id: id, children: children, content: content)
    }

    public func _tableRows(into rows: inout [TableRowEntry<Data.Element>]) {
        append(roots(), ancestors: [], to: &rows)
    }

    private func append(_ level: Level, ancestors: Set<ID>, to rows: inout [TableRowEntry<Data.Element>]) {
        for node in level {
            let id = identify(node)
            guard !ancestors.contains(id) else { continue }
            let start = rows.count
            content(node)._tableRows(into: &rows)
            guard start < rows.count else { continue }
            // As with DisclosureTableRow, the first label row owns the disclosure.
            rows[start].outlineID = AnyHashable(id)
            if let nested = children(node) {
                // Defer user row builders until the branch becomes visible.
                rows[start].outlineChildren = {
                    var result: [TableRowEntry<Data.Element>] = []
                    append(nested, ancestors: ancestors.union([id]), to: &result)
                    return result
                }
            }
        }
    }
}
