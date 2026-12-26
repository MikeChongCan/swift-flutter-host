/// The deepest visible stack gets the first chance to pop. A presentation
/// captures its own preference so a modal never pops the view underneath.
typealias BackPath = Binding<[AnyHashable]>

struct NavigationBackKey: PreferenceKey {
    static var defaultValue: [BackPath] { [] }

    static func reduce(value: inout [BackPath], nextValue: () -> [BackPath]) {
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
        return presentations.backPresentation != nil || presentations.rootBack?.peekValue?.contains { !$0.wrappedValue.isEmpty } == true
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
        if let path = target?.peekValue?.first(where: { !$0.wrappedValue.isEmpty }) {
            path.wrappedValue.removeLast()
            return true
        }
        guard let top else { return false }
        if top.kind != .windowCover { top.interactiveDismiss() }
        return true
    }
}
