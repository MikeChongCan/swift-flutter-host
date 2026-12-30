import Foundation

/// The deepest visible stack gets the first chance to pop. A presentation
/// captures its own preference so a modal never pops the view underneath.
enum BackTarget {
    case path(Binding<[AnyHashable]>, NavigationDestinations)
    case action(@MainActor () -> Void)

    @MainActor var available: Bool {
        switch self {
        case .path(let path, _): !path.wrappedValue.isEmpty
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

@MainActor
struct BackPreview {
    let stack: NavigationDestinations
    let path: [AnyHashable]
    let fromRight: Bool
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

    private var backTarget: BackTarget? {
        let top = presentations.backPresentation
        let target = top == nil ? presentations.rootBack : top?.back
        return target?.peekValue?.first(where: { $0.available })
    }

    /// Android owns progress until cancel or commit. A plain action or sheet
    /// has no underlying navigation page, so the ordinary Back path handles it.
    @_spi(FlutterBackend)
    public func beginBackPreview(fromRight: Bool) -> Bool {
        endBackPreview(commit: false)
        guard _environment.interfaceFamily == .phone,
              case let .path(path, stack) = backTarget else { return false }
        presentations.backPreview = BackPreview(stack: stack, path: path.wrappedValue, fromRight: fromRight)
        return true
    }

    @_spi(FlutterBackend)
    public func updateBackPreview(_ fraction: Double) {
        guard fraction.isFinite, let preview = presentations.backPreview else { return }
        guard case let .path(path, stack) = backTarget, stack === preview.stack,
              path.wrappedValue == preview.path else {
            endBackPreview(commit: false)
            return
        }
        stack.backOffset = CGFloat(min(max(fraction, 0), 1)) * (preview.fromRight ? -1 : 1)
    }

    @_spi(FlutterBackend)
    public func endBackPreview(commit: Bool) {
        guard let preview = presentations.backPreview else { return }
        presentations.backPreview = nil
        preview.stack.backOffset = 0
        // A new modal, an app edit or a replacement stack invalidates the gesture.
        guard commit, case let .path(path, stack) = backTarget,
              stack === preview.stack, path.wrappedValue == preview.path else { return }
        path.wrappedValue.removeLast()
    }

    @discardableResult
    public func handleBack() -> Bool {
        guard _environment.interfaceFamily == .phone else { return false }
        endBackPreview(commit: false)
        if let back = backTarget {
            switch back {
            case .path(let path, _): path.wrappedValue.removeLast()
            case .action(let action): action()
            }
            return true
        }
        guard let top = presentations.backPresentation else { return false }
        if top.kind != .windowCover { top.interactiveDismiss() }
        return true
    }
}
