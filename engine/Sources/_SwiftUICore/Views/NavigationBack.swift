/// The deepest visible stack gets the first chance to pop. A presentation
/// captures its own preference so a modal never pops the view underneath.
enum BackTarget {
    case path(Binding<[AnyHashable]>)
    case action(@MainActor () -> Void)

    @MainActor var available: Bool {
        switch self {
        case .path(let path): !path.wrappedValue.isEmpty
        case .action: true
        }
    }
}

extension View {
    /// System Back for a phone screen driven directly by state. A sheet or a
    /// navigation stack inside this view always gets the first chance.
    public func _onSystemBack(enabled: Bool = true, perform action: @escaping @MainActor () -> Void) -> some View {
        transformPreference(NavigationBackKey.self) { targets in
            if enabled { targets.append(.action(action)) }
        }
    }
}

struct NavigationBackKey: PreferenceKey {
    static var defaultValue: [BackTarget] { [] }

    static func reduce(value: inout [BackTarget], nextValue: () -> [BackTarget]) {
        value.append(contentsOf: nextValue())
    }
}

extension ViewGraph {
    func installBackPreference(_ outputs: _ViewOutputs, in subgraph: Subgraph) {
        presentations.rootBack = outputs.preferences.attribute(for: NavigationBackKey.self, in: subgraph)
        presentations.rootBack?.isEager = true
    }

    /// Whether a system back request belongs to this graph. A disabled
    /// interactive dismissal still claims Back to protect the modal.
    public var canGoBack: Bool {
        guard _environment.interfaceFamily == .phone else { return false }
        return presentations.backPresentation != nil || presentations.rootBack?.peekValue?.contains { $0.available } == true
    }

    public var onCanGoBackChange: ((Bool) -> Void)? {
        get { presentations.onCanGoBackChange }
        set { presentations.onCanGoBackChange = newValue }
    }

    func refreshCanGoBack() {
        let current = canGoBack
        guard current != presentations.lastCanGoBack else { return }
        presentations.lastCanGoBack = current
        onCanGoBackChange?(current)
    }

    @discardableResult
    public func handleBack() -> Bool {
        guard _environment.interfaceFamily == .phone else { return false }
        let top = presentations.backPresentation
        let target = top == nil ? presentations.rootBack : top?.back
        if let back = target?.peekValue?.first(where: { $0.available }) {
            switch back {
            case .path(let path): path.wrappedValue.removeLast()
            case .action(let action): action()
            }
            return true
        }
        guard let top else { return false }
        if top.kind != .windowCover { top.interactiveDismiss() }
        return true
    }
}
