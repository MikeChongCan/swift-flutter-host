/// Sibling content shared by view and non-view builders.
public struct TupleContent<each Content> {
    public var content: (repeat each Content)

    public init(_ content: (repeat each Content)) {
        self.content = content
    }

    public var body: Never { primitiveBody(Self.self) }
}

extension TupleContent: Sendable where repeat each Content: Sendable {}

public typealias EmptyContent = EmptyView

extension TupleContent: View where repeat each Content: View {
    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        inputs.makeUnary(list: _makeViewList(view: view, inputs: inputs.listInputs).list)
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let tuple = view.project(inputs) { TupleView($0.content) }
        return TupleView._makeViewList(view: tuple, inputs: inputs)
    }
}

extension TupleContent: _ChildrenReadable, _MenuItemsConvertible where repeat each Content: View {
    var _children: [any View] {
        var children: [any View] = []
        repeat children.append(each content)
        return children
    }

    func _menuItems(environment: EnvironmentValues, into items: inout [MenuItem]) {
        repeat MenuItems.collect(each content, environment: environment, into: &items)
    }
}

extension TupleContent: ToolbarContent where repeat each Content: ToolbarContent {
    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        repeat (each content)._toolbarItems(into: &items)
    }
}

extension TupleContent: Commands where repeat each Content: Commands {
    public func _commandEntries(into entries: inout [CommandEntry]) {
        repeat (each content)._commandEntries(into: &entries)
    }
}
