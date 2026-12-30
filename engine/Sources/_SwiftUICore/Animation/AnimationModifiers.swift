import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Subtree-scoped transaction adjustments (`.animation(_:value:)`, `.transaction { }`), resolved
/// lazily for each change against the update's root transaction (outermost scope first).
@MainActor
final class AnimationScope {
    enum Kind {
        /// Animate with `animation` when the observed value changed in the current update.
        case value(changed: @MainActor () -> Bool, animation: @MainActor () -> Animation?)
        /// Always apply (deprecated `.animation(_:)`).
        case always(@MainActor () -> Animation?)
        case transform(@MainActor (inout Transaction) -> Void)
    }

    let parent: AnimationScope?
    let kind: Kind

    init(parent: AnimationScope?, kind: Kind) {
        self.parent = parent
        self.kind = kind
    }

    func resolve(_ base: Transaction) -> Transaction {
        var transaction = parent?.resolve(base) ?? base
        AnyAttribute.withoutDependencies {
            switch kind {
            case let .value(changed, animation):
                if changed(), !transaction.disablesAnimations { transaction.animation = animation() }
            case let .always(animation):
                if !transaction.disablesAnimations { transaction.animation = animation() }
            case let .transform(transform):
                transform(&transaction)
            }
        }
        return transaction
    }
}

extension _ViewInputs {
    /// The transaction a change of this view was made in.
    var transaction: Transaction {
        let resolved = animationScope?.resolve(host.currentTransaction) ?? host.currentTransaction
        // Like SwiftUI, the initial build of a graph never animates (transaction modifiers
        // included); changes made from onAppear land in the next pass.
        guard host.updateSequence > 1 else {
            var initial = resolved
            initial.animation = nil
            return initial
        }
        return resolved
    }
}

public struct _ValueAnimationModifier<Value: Equatable>: ViewModifier {
    let animation: Animation?
    let value: Value
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let host = inputs.host
        let source = modifier.attribute
        let changedInUpdate = LastValue<Int>()
        let observer = Attribute<Value>(inputs.subgraph, isEqual: { $0 == $1 }) { source.value.value }
        observer.order = inputs.depth
        var first = true
        observer.onChange = { [unowned host] _ in
            if first { first = false; return }
            changedInUpdate.value = host.updateSequence
        }
        observer.isEager = true
        var childInputs = inputs
        childInputs.animationScope = AnimationScope(parent: inputs.animationScope, kind: .value(
            changed: { [unowned host] in
                _ = observer.value // make sure the comparison ran in this update
                return changedInUpdate.value == host.updateSequence
            },
            animation: { source.value.animation }
        ))
        return body(childInputs)
    }

    public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        // Applies to the elements' unary graphs (per-element, like other modifiers).
        let content = body(inputs)
        let list = content.list.mapElements(in: inputs.subgraph) { element in
            ViewListElement(traits: element.traits) { placement in
                Self._makeView(modifier: modifier, inputs: inputs.instantiate(placement)) { element.make($0) }
            }
        }
        return _ViewListOutputs(list: list)
    }
}

public struct _AlwaysAnimationModifier: ViewModifier {
    let animation: Animation?
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        var childInputs = inputs
        let source = modifier.attribute
        childInputs.animationScope = AnimationScope(parent: inputs.animationScope, kind: .always { source.value.animation })
        return body(childInputs)
    }
}

public struct _TransactionModifier: ViewModifier {
    let transform: @MainActor (inout Transaction) -> Void
    var scoped = false
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        var childInputs = inputs
        let source = modifier.attribute
        if AnyAttribute.withoutDependencies({ modifier.value.scoped }) {
            childInputs.savedAnimationScope = _SavedAnimationScope(inputs.animationScope)
        }
        childInputs.animationScope = AnimationScope(parent: inputs.animationScope, kind: .transform { source.value.transform(&$0) })
        return body(childInputs)
    }
}

/// `transaction(value:_:)`: transforms the transaction only in updates where `value` changed.
public struct _ValueTransactionModifier<Value: Equatable>: ViewModifier {
    let value: Value
    let transform: @MainActor (inout Transaction) -> Void
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let host = inputs.host
        let source = modifier.attribute
        let changedInUpdate = LastValue<Int>()
        let observer = Attribute<Value>(inputs.subgraph, isEqual: { $0 == $1 }) { source.value.value }
        observer.order = inputs.depth
        var first = true
        observer.onChange = { [unowned host] _ in
            if first { first = false; return }
            changedInUpdate.value = host.updateSequence
        }
        observer.isEager = true
        var childInputs = inputs
        childInputs.animationScope = AnimationScope(parent: inputs.animationScope, kind: .transform { [unowned host] transaction in
            _ = observer.value // make sure the comparison ran in this update
            if changedInUpdate.value == host.updateSequence { source.value.transform(&transaction) }
        })
        return body(childInputs)
    }

    public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let content = body(inputs)
        let list = content.list.mapElements(in: inputs.subgraph) { element in
            ViewListElement(traits: element.traits) { placement in
                Self._makeView(modifier: modifier, inputs: inputs.instantiate(placement)) { element.make($0) }
            }
        }
        return _ViewListOutputs(list: list)
    }
}

extension View {
    public func animation<V: Equatable>(_ animation: Animation?, value: V) -> some View {
        modifier(_ValueAnimationModifier(animation: animation, value: value))
    }

    @available(*, deprecated, message: "Use animation(_:value:) instead.")
    public func animation(_ animation: Animation?) -> some View {
        modifier(_AlwaysAnimationModifier(animation: animation))
    }

    public func transaction(_ transform: @escaping @MainActor (inout Transaction) -> Void) -> some View {
        modifier(_TransactionModifier(transform: transform))
    }

    /// Transform only the modifiers applied by the body. Its placeholder
    /// restores the transaction of the surrounding view.
    public func transaction<V: View>(_ transform: @escaping @MainActor (inout Transaction) -> Void,
                                     @ViewBuilder body: (PlaceholderContentView<Self>) -> V) -> some View {
        body(PlaceholderContentView(content: modifier(_RestoreAnimationScope())))
            .modifier(_TransactionModifier(transform: transform, scoped: true))
    }

    public func transaction<V: Equatable>(value: V, _ transform: @escaping @MainActor (inout Transaction) -> Void) -> some View {
        modifier(_ValueTransactionModifier(value: value, transform: transform))
    }
}

// MARK: - Transitions

/// How a view enters/leaves when inserted/removed in an animated transaction. Applied by the
/// renderer to the platform views of the inserted/removed subtree.
public struct AnyTransition: Sendable {
    /// Presentation offsets applied in the "active" (not yet inserted / being removed) state.
    struct Effect: Sendable, Equatable {
        var opacity: Double = 1
        var scale: CGSize = CGSize(width: 1, height: 1)
        var scaleAnchor: UnitPoint = .center
        var offset: CGSize = .zero
        /// Offset as a fraction of the view's own size (move/slide).
        var relativeOffset: CGSize = .zero
        var rotationDegrees: Double = 0
        var blurRadius: CGFloat = 0
        var clip: TransitionClip?
        var symbol: SymbolTransitionFrame?

        func timing(_ animation: Animation?) -> Animation? {
            guard let symbol, let animation else { return animation }
            return symbol.timing(animation)
        }

        func combined(with other: Effect) -> Effect {
            if symbol != nil && other.symbol != nil { UnsupportedNotes.shared.add("transition with multiple symbol effects") }
            if clip != nil && other.clip != nil { UnsupportedNotes.shared.add("transition with multiple clips") }
            return Effect(
                opacity: opacity * other.opacity,
                scale: CGSize(width: scale.width * other.scale.width, height: scale.height * other.scale.height),
                scaleAnchor: other.scale == CGSize(width: 1, height: 1) ? scaleAnchor : other.scaleAnchor,
                offset: CGSize(width: offset.width + other.offset.width, height: offset.height + other.offset.height),
                relativeOffset: CGSize(width: relativeOffset.width + other.relativeOffset.width, height: relativeOffset.height + other.relativeOffset.height),
                rotationDegrees: rotationDegrees + other.rotationDegrees,
                blurRadius: hypot(blurRadius, other.blurRadius),
                clip: clip ?? other.clip,
                symbol: symbol ?? other.symbol
            )
        }

        static let identity = Effect()
    }

    var insertion: Effect
    var removal: Effect
    var animation: Animation?

    init(insertion: Effect, removal: Effect) {
        self.insertion = insertion
        self.removal = removal
    }

    init(_ effect: Effect) { self.init(insertion: effect, removal: effect) }

    public static let identity = AnyTransition(.identity)
    public static let opacity = AnyTransition(Effect(opacity: 0))
    public static let scale = AnyTransition.scale(scale: 0)
    public static let slide = AnyTransition(insertion: Effect(relativeOffset: CGSize(width: -1, height: 0)), removal: Effect(relativeOffset: CGSize(width: 1, height: 0)))

    public static func scale(scale: CGFloat, anchor: UnitPoint = .center) -> AnyTransition {
        AnyTransition(Effect(scale: CGSize(width: scale, height: scale), scaleAnchor: anchor))
    }

    public static func move(edge: Edge) -> AnyTransition {
        let offset: CGSize
        switch edge {
        case .top: offset = CGSize(width: 0, height: -1)
        case .bottom: offset = CGSize(width: 0, height: 1)
        case .leading: offset = CGSize(width: -1, height: 0)
        case .trailing: offset = CGSize(width: 1, height: 0)
        }
        return AnyTransition(Effect(relativeOffset: offset))
    }

    public static func push(from edge: Edge) -> AnyTransition {
        var inserted = move(edge: edge).insertion
        inserted.opacity = 0
        let opposite: Edge = [.top: .bottom, .bottom: .top, .leading: .trailing, .trailing: .leading][edge]!
        var removal = move(edge: opposite).removal
        removal.opacity = 0
        return AnyTransition(insertion: inserted, removal: removal)
    }

    public static var blurReplace: AnyTransition { .blurReplace(.downUp) }
    public static func blurReplace(_ config: BlurReplaceTransition.Configuration = .downUp) -> AnyTransition {
        let transition = BlurReplaceTransition(configuration: config)
        return AnyTransition(insertion: transition.effect(.willAppear), removal: transition.effect(.didDisappear))
    }

    public static func offset(_ offset: CGSize) -> AnyTransition { AnyTransition(Effect(offset: offset)) }
    public static func offset(x: CGFloat = 0, y: CGFloat = 0) -> AnyTransition { .offset(CGSize(width: x, height: y)) }

    public static func asymmetric(insertion: AnyTransition, removal: AnyTransition) -> AnyTransition {
        AnyTransition(insertion: insertion.insertion, removal: removal.removal)
    }

    public func combined(with other: AnyTransition) -> AnyTransition {
        AnyTransition(insertion: insertion.combined(with: other.insertion), removal: removal.combined(with: other.removal))
    }

    public func animation(_ animation: Animation?) -> AnyTransition {
        var copy = self
        copy.animation = animation
        return copy
    }
}

extension AnyTransition: _GraphComparable {
    public static func _isIdentical(_ lhs: AnyTransition, _ rhs: AnyTransition) -> Bool {
        lhs.insertion == rhs.insertion && lhs.removal == rhs.removal && lhs.animation == rhs.animation
    }
}

public struct _TransitionModifier: ViewModifier {
    let transition: AnyTransition
    var followsTransitionUpdates = false
    public typealias Body = Never

    private static func symbolEnvironment(_ transition: AnyTransition, inputs: _ViewListInputs) -> Attribute<EnvironmentValues> {
        let insertion = transition.insertion.symbol, removal = transition.removal.symbol
        guard insertion != nil || removal != nil else { return inputs.environment }
        return inputs.environment.map(inputs.subgraph) { environment in
            var child = environment
            child._symbolTransition.include(insertion)
            child._symbolTransition.include(removal)
            return child
        }
    }

    public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
                                     body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        // Each element captures the list environment before its unary view
        // is made. Reserve the symbol's layers before that capture.
        var child = inputs
        if inputs.host.renderer.backend.supportsSymbolPaint {
            let transition = AnyAttribute.withoutDependencies { modifier.value.transition }
            child.environment = symbolEnvironment(transition, inputs: inputs)
        }
        return _ViewListOutputs(list: applyToEach(of: body(child).list, modifier: modifier, inputs: inputs))
    }

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let renderer = inputs.host.renderer
        let group = renderer.makeGroup(path: inputs.path)
        var transition = AnyAttribute.withoutDependencies { modifier.attribute.value.transition }
        if transition.insertion.blurRadius > 0 || transition.removal.blurRadius > 0 {
            if !renderer.backend.supportsCompositing || transition.insertion.clip != nil || transition.removal.clip != nil {
                let reason = renderer.backend.supportsCompositing ? "transition blur combined with a clip" : "transition blur"
                renderer.backend.reportUnsupported(reason, path: inputs.path)
                transition.insertion.blurRadius = 0
                transition.removal.blurRadius = 0
            }
        }
        if !renderer.backend.supportsSymbolPaint, transition.insertion.symbol != nil || transition.removal.symbol != nil {
            renderer.backend.reportUnsupported("SymbolEffectTransition", path: inputs.path)
            transition.insertion.symbol = nil
            transition.removal.symbol = nil
        }
        let followsUpdates = AnyAttribute.withoutDependencies { modifier.value.followsTransitionUpdates }
        group.transition = transition
        renderer.append(group, to: inputs.render.parent)
        inputs.subgraph.onDestroy { renderer.remove(group) }
        if followsUpdates {
            let current = Attribute<AnyTransition>(inputs.subgraph, isEqual: { AnyTransition._isIdentical($0, $1) }) {
                modifier.value.transition
            }
            current.onChange = { group.transition = $0 }
            current.isEager = true
        }
        var childInputs = inputs
        childInputs.render = _RenderInputs(parent: group, origin: inputs.render.origin)
        let hasSymbolMotion = transition.insertion.symbol != nil || transition.removal.symbol != nil
        if hasSymbolMotion {
            childInputs.environment = symbolEnvironment(transition, inputs: inputs.listInputs)
        }
        // The group retains all descendants during removal, including inline symbols.
        if followsUpdates || hasSymbolMotion || transition.insertion.clip != nil || transition.removal.clip != nil
            || transition.insertion.blurRadius > 0 || transition.removal.blurRadius > 0 {
            childInputs.render = childInputs.makePlatformNode(content: inputs.constant(.effect(.group)))
        }
        return body(childInputs)
    }
}

extension View {
    public func transition(_ transition: AnyTransition) -> some View {
        modifier(_TransitionModifier(transition: transition))
    }
}

public struct BlurReplaceTransition: Transition, Sendable {
    public enum Configuration: Hashable, Sendable { case downUp, upUp }
    public var configuration: Configuration

    nonisolated public init(configuration: Configuration = .downUp) { self.configuration = configuration }

    nonisolated func effect(_ phase: TransitionPhase) -> AnyTransition.Effect {
        if phase.isIdentity { return .identity }
        let scale: CGFloat = phase == .didDisappear && configuration == .upUp ? 1.2 : 0.8
        return .init(opacity: 0, scale: CGSize(width: scale, height: scale), blurRadius: 8)
    }

    public func body(content: Content, phase: TransitionPhase) -> some View {
        let current = effect(phase)
        content.opacity(current.opacity).scaleEffect(current.scale).blur(radius: current.blurRadius)
    }
}

extension Transition where Self == BlurReplaceTransition {
    public static var blurReplace: Self { Self() }
    public static func blurReplace(_ configuration: BlurReplaceTransition.Configuration) -> Self {
        Self(configuration: configuration)
    }
}

// MARK: - animation(_:body:)

@MainActor
final class _SavedAnimationScope {
    let scope: AnimationScope?
    init(_ scope: AnimationScope?) { self.scope = scope }
}

/// Animates changes of the modifiers in its body with `animation` (whatever the transaction).
public struct _ScopedAnimationModifier: ViewModifier {
    let animation: Animation?
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let source = modifier.attribute
        var childInputs = inputs
        childInputs.savedAnimationScope = _SavedAnimationScope(inputs.animationScope)
        childInputs.animationScope = AnimationScope(parent: inputs.animationScope, kind: .always { source.value.animation })
        return body(childInputs)
    }
}

/// The content of `animation(_:body:)`: not animated by the body's animation.
struct _RestoreAnimationScope: ViewModifier {
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        var childInputs = inputs
        if let saved = inputs.savedAnimationScope {
            childInputs.animationScope = saved.scope
            childInputs.savedAnimationScope = nil
        }
        return body(childInputs)
    }
}

extension View {
    /// Animates the modifiers applied in `body` with `animation`; the content itself is not.
    public func animation<V: View>(_ animation: Animation?, @ViewBuilder body: (PlaceholderContentView<Self>) -> V) -> some View {
        body(PlaceholderContentView(content: modifier(_RestoreAnimationScope()))).modifier(_ScopedAnimationModifier(animation: animation))
    }
}
