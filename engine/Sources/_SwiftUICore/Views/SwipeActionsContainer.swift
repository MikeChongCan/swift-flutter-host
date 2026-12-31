import Foundation

private enum SwipeActionsScopeKey: EnvironmentKey {
    static var defaultValue: _ListGestureState? { nil }
}

extension EnvironmentValues {
    var swipeActionsScope: _ListGestureState? {
        get { self[SwipeActionsScopeKey.self] }
        set { self[SwipeActionsScopeKey.self] = newValue }
    }
}

extension View {
    public func swipeActionsContainer() -> some View { modifier(SwipeActionsContainerModifier()) }
}

private struct SwipeActionsContainerModifier: ViewModifier {
    @State private var gestures = _ListGestureState()

    func body(content: Content) -> some View {
        content.environment(\.swipeActionsScope, gestures)
            .onScrollPhaseChange { _, phase in if phase == .interacting || phase == .decelerating { gestures.closeSwipe() } }
    }
}

struct SwipeActionsRegistration: ViewModifier {
    let actions: _RowSwipeActions
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        guard AnyAttribute.withoutDependencies({ inputs.environment.value.listContext == nil && inputs.environment.value.swipeActionsScope != nil }) else {
            return body(inputs)
        }
        let standalone = modifier.project(inputs) { value in interactions([AnyView(value.actions)]) }
        return _ListRowInteractions._makeView(modifier: standalone, inputs: inputs, body: body)
    }

    static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
                              body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let trait = modifier.project(inputs) { source in
            _TraitTransformModifier<SwipeActionsTraitKey> { $0.append(AnyView(source.actions)) }
        }
        return _TraitTransformModifier<SwipeActionsTraitKey>._makeViewList(modifier: trait, inputs: inputs, body: body)
    }

    static func interactions(_ actions: [AnyView]) -> _ListRowInteractions {
        _ListRowInteractions(swipeActions: actions, delete: nil, reorder: nil, target: nil, rowDisabled: false)
    }
}

extension ViewList {
    @MainActor func standaloneSwipeRows(in inputs: _ViewInputs) -> ViewList {
        let standalone = AnyAttribute.withoutDependencies {
            inputs.environment.value.listContext == nil && inputs.environment.value.swipeActionsScope != nil
        }
        guard standalone else { return self }
        return mapElements(in: inputs.subgraph) { element in
            guard let actions = element.traits[SwipeActionsTraitKey.self] else { return element }
            var row = element
            row.make = { placement in
                let modifier = Attribute(placement.subgraph) { SwipeActionsRegistration.interactions(actions.value) }
                return _ListRowInteractions._makeView(modifier: _GraphValue(modifier), inputs: placement) { element.make($0) }
            }
            return row
        }
    }
}
