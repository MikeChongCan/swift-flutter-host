import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif
#if canImport(CoreTransferable)
import CoreTransferable
#endif

// MARK: - Focusable views


public struct FocusInteractions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let activate = FocusInteractions(rawValue: 1)
    public static let edit = FocusInteractions(rawValue: 2)
    public static let automatic: FocusInteractions = [.activate, .edit]
}

/// A view that can take keyboard focus (and then receives key presses and focus state).
public struct _FocusableModifier: ViewModifier {
    let isFocusable: Bool
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "focusable")
        let environment = inputs.environment
        let focus = FocusRequest.Memory()
        let content = Attribute<RenderContent>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let env = environment.value
            // A disabled view gives up the keyboard and can't take it
            guard modifier.attribute.value.isFocusable, env.isEnabled else { return .effect(.group) }
            return .effect(.focusable(wantsFocus: env.focusRequest?.isWanted(focus) ?? false, showsFocusRing: env.isFocusEffectEnabled))
        }
        var actions = RenderActions()
        actions.focusChanged = inputs.focusHandler(focus)
        var childInputs = inputs
        childInputs.render = inputs.makePlatformNode(content: content, actions: actions)
        return body(childInputs)
    }
}

extension View {
    public func focusable(_ isFocusable: Bool = true) -> some View { modifier(_FocusableModifier(isFocusable: isFocusable)) }
    public func focusable(_ isFocusable: Bool = true, interactions: FocusInteractions) -> some View { modifier(_FocusableModifier(isFocusable: isFocusable)) }
    public func focusEffectDisabled(_ disabled: Bool = true) -> some View { environment(\.isFocusEffectEnabled, !disabled) }

    /// Focuses `value` when the view appears and nothing is focused yet.
    public func defaultFocus<V: Hashable>(_ binding: FocusState<V>.Binding, _ value: V, priority: DefaultFocusEvaluationPriority = .automatic) -> some View {
        onAppear {
            if _isUnfocused(binding.wrappedValue) { binding.wrappedValue = value }
        }
    }

    /// Focus sections and default-focus preferences steer the tvOS/visionOS focus engine; macOS
    /// moves keyboard focus through the key-view loop instead.
    public func focusSection() -> some View { _unsupported() }
    public func prefersDefaultFocus(_ prefersDefaultFocus: Bool = true, in namespace: Namespace.ID) -> some View { _unsupported(prefersDefaultFocus) }
    public func focusScope(_ namespace: Namespace.ID) -> some View { _unsupported() }
}

public struct DefaultFocusEvaluationPriority: Hashable, Sendable {
    let value: Int
    public static let automatic = DefaultFocusEvaluationPriority(value: 0)
    public static let userInitiated = DefaultFocusEvaluationPriority(value: 1)
}

extension _ViewInputs {
    /// Tells the `FocusState`s around a view that it got or lost the focus. They can outlive the view: when it goes
    /// away with the focus, they are told so here, as no event of its node is heard after that.
    func focusHandler(_ focus: FocusRequest.Memory) -> @MainActor (Bool) -> Void {
        let environment = self.environment
        let holding = LastValue<FocusRequest>()
        subgraph.onDestroy { [weak host] in
            guard let request = holding.value else { return }
            holding.value = nil
            host?.enqueueAfterUpdate { request.setFocused(false, focus) }
        }
        return { focused in
            let request = AnyAttribute.withoutDependencies { environment.value.focusRequest }
            holding.value = focused ? request : nil
            request?.setFocused(focused, focus)
        }
    }
}

/// `false` / `nil` focus values mean "nothing focused".
func _isUnfocused<V>(_ value: V) -> Bool {
    if let flag = value as? Bool { return !flag }
    if case Optional<Any>.none = value as Any? ?? nil { return true }
    let mirror = Mirror(reflecting: value)
    return mirror.displayStyle == .optional && mirror.children.isEmpty
}

// MARK: - Commands (responder-chain actions)

/// Handles a responder-chain action (`copy:`, `cut:`, `onCommand(#selector(...))`) while the view
/// exists; the most recently built handler for a selector wins.
struct _CommandModifier: PlatformEffectModifier {
    static var hasActions: Bool { true }
    let selector: String
    let action: (() -> Void)?
    static var pathComponent: String { "onCommand" }
    func effect(size: CGSize) -> DisplayEffect { .group }
    func actions(modifier: Attribute<Self>) -> RenderActions {
        var actions = RenderActions()
        let selector = AnyAttribute.withoutDependencies { modifier.value.selector }
        actions.commands[selector] = { [weak modifier] in
            guard let modifier else { return false }
            guard let action = AnyAttribute.withoutDependencies({ modifier.value.action }) else { return false }
            action()
            return true
        }
        return actions
    }
}

extension View {
    #if canImport(ObjectiveC)
    /// macOS: performs `action` for the responder-chain action `selector` (e.g. a menu item's).
    public func onCommand(_ selector: Selector, perform action: (() -> Void)?) -> some View {
        modifier(_CommandModifier(selector: NSStringFromSelector(selector), action: action))
    }
    #endif

    /// Edit > Copy: the items are written to the pasteboard.
    public func onCopyCommand(perform payloadAction: (() -> [NSItemProvider])?) -> some View {
        modifier(_PasteboardWriteModifier(selector: "copy:", items: payloadAction.map { action in { action().map { $0 as Any } } }))
    }

    /// Edit > Cut: the items are written to the pasteboard (the action removes them).
    public func onCutCommand(perform payloadAction: (() -> [NSItemProvider])?) -> some View {
        modifier(_PasteboardWriteModifier(selector: "cut:", items: payloadAction.map { action in { action().map { $0 as Any } } }))
    }

    #if canImport(CoreTransferable)
    /// Edit > Copy writes `payload`.
    public func copyable<T: Transferable>(_ payload: @autoclosure @escaping () -> [T]) -> some View {
        modifier(_PasteboardWriteModifier(selector: "copy:", items: { payload().map { _shareItem($0) } }))
    }

    /// Edit > Cut writes what `payloadAction` returns (it removes the items).
    public func cuttable<T: Transferable>(for payloadType: T.Type = T.self, action payloadAction: @escaping @MainActor () -> [T]) -> some View {
        modifier(_PasteboardWriteModifier(selector: "cut:", items: { payloadAction().map { _shareItem($0) } }))
    }

    /// Edit > Paste delivers pasteboard contents of `payloadType`.
    public func pasteDestination<T: Transferable>(for payloadType: T.Type = T.self, action: @escaping @MainActor ([T]) -> Void, validator: @escaping @MainActor ([T]) -> [T] = { $0 }) -> some View {
        let types = [UTType.fileURL, .url, .utf8PlainText, .plainText, .data, .image, .item].map(\.identifier)
        return modifier(_PasteCommandModifier(types: types, action: { providers in
            let providers = providers.compactMap { $0 as? NSItemProvider }
            guard !providers.isEmpty else { return }
            // Load every item, then deliver them together (in pasteboard order) on the main actor.
            let collector = _PasteCollector<T>(count: providers.count) { items in
                let valid = validator(items)
                if !valid.isEmpty { action(valid) }
            }
            for (index, provider) in providers.enumerated() {
                _ = provider.loadTransferable(type: T.self) { result in
                    let item = UncheckedSendable(try? result.get())
                    DispatchQueue.main.async { MainActor.assumeIsolated { collector.deliver(item.value, at: index) } }
                }
            }
        }))
    }
    #endif
}

/// Gathers asynchronously loaded paste items.
@MainActor
final class _PasteCollector<T> {
    private var items: [T?]
    private var remaining: Int
    private let completion: @MainActor ([T]) -> Void

    init(count: Int, completion: @escaping @MainActor ([T]) -> Void) {
        items = Array(repeating: nil, count: count)
        remaining = count
        self.completion = completion
    }

    func deliver(_ item: T?, at index: Int) {
        items[index] = item
        remaining -= 1
        if remaining == 0 { completion(items.compactMap { $0 }) }
    }
}

/// Writes items to the platform pasteboard for a responder-chain action.
struct _PasteboardWriteModifier: ViewModifier {
    let selector: String
    let items: (@MainActor () -> [Any])?
    @Environment(\._pasteboard) private var pasteboard

    func body(content: Content) -> some View {
        let pasteboard = self.pasteboard
        var action: (@MainActor () -> Void)?
        if let items {
            action = { pasteboard.write(items()) }
        }
        return content.modifier(_CommandModifier(selector: selector, action: action))
    }
}

/// Environment hook to the backend's pasteboard.
public struct PasteboardWriter: @unchecked Sendable {
    let write: @MainActor ([Any]) -> Void
}

struct PasteboardWriterKey: EnvironmentKey { static let defaultValue = PasteboardWriter { _ in } }

/// The system pasteboard for code outside a view, e.g. a "copy" helper (SwiftUI extension; SwiftUI
/// apps use `NSPasteboard`/`UIPasteboard`). Writes go through the most recently created view graph's backend.
@MainActor
public final class Pasteboard {
    public static let general = Pasteboard()
    weak var backend: (any RenderBackend)?

    /// Replaces the pasteboard's contents with items (strings, URLs, images…).
    public func setItems(_ items: [Any]) { backend?.writeToPasteboard(items) }
    public func setString(_ string: String) { setItems([string]) }
    /// The text on the pasteboard, or nil when it holds none.
    public func string() -> String? { backend?.readPasteboardString() }
}

extension EnvironmentValues {
    public var _pasteboard: PasteboardWriter {
        get { self[PasteboardWriterKey.self] }
        set { self[PasteboardWriterKey.self] = newValue }
    }
}

extension ViewGraph {
    /// Whether some view handles the responder-chain action `selector`.
    public func canHandleCommand(_ selector: String) -> Bool { commandHandler(for: selector) != nil }

    /// Performs the responder-chain action `selector`; false when no view handles it.
    @discardableResult
    public func handleCommand(_ selector: String) -> Bool {
        guard let handler = commandHandler(for: selector) else { return false }
        let handled = handler()
        update()
        return handled
    }

    private func commandHandler(for selector: String) -> (@MainActor () -> Bool)? {
        var handler: (@MainActor () -> Bool)?
        func visit(_ node: RenderNode) {
            if let candidate = node.actions.commands[selector] { handler = candidate }
            for child in node.children { visit(child) }
        }
        visit(renderer.root)
        return handler
    }
}

// MARK: - Modifier keys

/// One `onModifierKeysChanged` registration.
@MainActor
final class ModifierKeysObserver {
    var mask: EventModifiers = .all
    var action: (@MainActor (EventModifiers, EventModifiers) -> Void)?
    var last: EventModifiers = []
}

extension ViewGraph {
    /// Interest outside the render tree. The Flutter host registers on the window while this is true.
    @_spi(FlutterBackend) public var needsWindowKeys: Bool {
        !modifierKeysObservers.isEmpty || !AppRuntime.commands.isEmpty
    }

    /// The pressed modifier keys changed (backends forward flag changes).
    public func handleModifierFlags(_ modifiers: EventModifiers) {
        receiveModifierFlags(modifiers)
        update()
    }

    /// Like handleModifierFlags, leaving the update for the next frame.
    @_spi(FlutterBackend) public func receiveModifierFlags(_ modifiers: EventModifiers) {
        guard currentModifierFlags != modifiers else { return }
        currentModifierFlags = modifiers
        for observer in modifierKeysObservers.values {
            let masked = modifiers.intersection(observer.mask)
            guard masked != observer.last else { continue }
            let old = observer.last
            observer.last = masked
            observer.action?(old, masked)
        }
    }
}

struct _ModifierKeysModifier: ViewModifier {
    let mask: EventModifiers
    let initial: Bool
    let action: @MainActor (EventModifiers, EventModifiers) -> Void
    @State private var observer = ModifierKeysObserver()

    func body(content: Content) -> some View {
        observer.mask = mask
        observer.action = action
        let observer = self.observer
        let initial = self.initial
        return content.modifier(_ModifierKeysRegistration(observer: observer, initial: initial))
    }
}

struct _ModifierKeysRegistration: ViewModifier {
    let observer: ModifierKeysObserver
    let initial: Bool
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let host = inputs.host
        let (observer, initial) = AnyAttribute.withoutDependencies { (modifier.attribute.value.observer, modifier.attribute.value.initial) }
        let key = ObjectIdentifier(observer)
        host.modifierKeysObservers[key] = observer
        observer.last = host.currentModifierFlags.intersection(observer.mask)
        if initial {
            let current = observer.last
            host.enqueueAfterUpdate { observer.action?(current, current) }
        }
        inputs.subgraph.onDestroy { [weak host] in host?.modifierKeysObservers[key] = nil }
        return body(inputs)
    }
}

extension View {
    public func onModifierKeysChanged(mask: EventModifiers = .all, initial: Bool = true, _ action: @escaping @MainActor (_ old: EventModifiers, _ new: EventModifiers) -> Void) -> some View {
        modifier(_ModifierKeysModifier(mask: mask, initial: initial, action: action))._needsHostEvent()
    }

    /// Shows `alternate` instead of this view while `modifiers` are held (menu items show it as
    /// their alternate).
    public func modifierKeyAlternate<V: View>(_ modifiers: EventModifiers, @ViewBuilder _ alternate: () -> V) -> some View {
        _ModifierKeyAlternate(content: self, alternate: alternate(), modifiers: modifiers)
    }
}

struct _ModifierKeyAlternate<Content: View, Alternate: View>: View {
    let content: Content
    let alternate: Alternate
    let modifiers: EventModifiers
    @State private var held = false

    var body: some View {
        Group {
            if held { alternate } else { content }
        }
        .onModifierKeysChanged(mask: modifiers) { _, new in held = new.isSuperset(of: modifiers) }
    }
}

// MARK: - Pointer

/// Mouse pointer shapes (`pointerStyle`).
public enum PointerStyle: Hashable, Sendable {
    case `default`, link, grabIdle, grabActive, horizontalText, verticalText, rectSelection, zoomIn, zoomOut
    case columnResize, rowResize
    case frameResize(position: FrameResizePosition, directions: FrameResizeDirection.Set = .all)

    public static func columnResize(directions: HorizontalDirection.Set) -> PointerStyle { .columnResize }
    public static func rowResize(directions: VerticalDirection.Set) -> PointerStyle { .rowResize }
}

public enum FrameResizePosition: Hashable, Sendable { case top, leading, bottom, trailing, topLeading, topTrailing, bottomLeading, bottomTrailing }
public enum FrameResizeDirection: Hashable, Sendable {
    case inward, outward
    public struct Set: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let inward = Set(rawValue: 1), outward = Set(rawValue: 2)
        public static let all: Set = [.inward, .outward]
    }
}
public enum HorizontalDirection: Int8, Codable, CaseIterable, Hashable, Sendable {
    case leading, trailing
    public struct Set: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let leading = Set(rawValue: 1), trailing = Set(rawValue: 2)
        public static let all: Set = [.leading, .trailing]
    }
}
public enum VerticalDirection: Int8, Codable, CaseIterable, Hashable, Sendable {
    case up, down
    public struct Set: OptionSet, Hashable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let up = Set(rawValue: 1), down = Set(rawValue: 2)
        public static let all: Set = [.up, .down]
    }
}

public struct _PointerModifier: ViewModifier {
    let style: PointerStyle?
    let isHidden: Bool
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "pointerStyle")
        let content = Attribute<RenderContent>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let current = modifier.attribute.value
            return .effect(.pointer(current.style, hidden: current.isHidden))
        }
        var childInputs = inputs
        childInputs.render = inputs.makePlatformNode(content: content)
        return body(childInputs)
    }
}

extension View {
    public func pointerStyle(_ style: PointerStyle?) -> some View { modifier(_PointerModifier(style: style, isHidden: false)) }
    public func pointerVisibility(_ visibility: Visibility) -> some View { modifier(_PointerModifier(style: nil, isHidden: visibility == .hidden)) }
}

// MARK: - Sensory feedback

/// Haptic feedback (the Force Touch trackpad on macOS).
public struct SensoryFeedback: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case success, warning, error, selection, increase, decrease, start, stop, alignment, levelChange, pathComplete, impact }
    public let kind: Kind
    /// For `.impact`: one of the two.
    public var weight: Weight?, flexibility: Flexibility?
    /// For `.impact`, 0 to 1.
    public var intensity = 1.0

    private init(kind: Kind) { self.kind = kind }

    public static let success = SensoryFeedback(kind: .success), warning = SensoryFeedback(kind: .warning), error = SensoryFeedback(kind: .error)
    public static let selection = SensoryFeedback(kind: .selection), increase = SensoryFeedback(kind: .increase), decrease = SensoryFeedback(kind: .decrease)
    public static let start = SensoryFeedback(kind: .start), stop = SensoryFeedback(kind: .stop)
    public static let alignment = SensoryFeedback(kind: .alignment), levelChange = SensoryFeedback(kind: .levelChange), pathComplete = SensoryFeedback(kind: .pathComplete)
    public static let impact = SensoryFeedback.impact()

    public enum PressFeedback: Hashable, Sendable { case button, buttonIconOnly, slider, tab, toggle }
    public enum ReleaseFeedback: Hashable, Sendable { case slider }
    public enum SelectionFeedback: Hashable, Sendable { case maximum, minimum, off, on }

    // Keep the exact request for equality. Hosts with only basic haptics
    // receive a compatible pattern and a diagnostic at delivery time.
    private enum ControlPattern: Hashable, Sendable {
        case press(PressFeedback), release(ReleaseFeedback), selection(SelectionFeedback)
    }
    private var pattern: ControlPattern?

    public static func press(_ feedback: PressFeedback) -> Self {
        var result = Self.impact(weight: feedback == .button ? .medium : .light)
        result.pattern = .press(feedback)
        return result
    }

    public static func release(_ feedback: ReleaseFeedback) -> Self {
        var result = Self.impact(flexibility: .soft)
        result.pattern = .release(feedback)
        return result
    }

    public static func selection(_ feedback: SelectionFeedback) -> Self {
        var result: Self
        switch feedback {
        case .maximum: result = .increase
        case .minimum: result = .decrease
        case .off, .on: result = .selection
        }
        result.pattern = .selection(feedback)
        return result
    }

    @MainActor fileprivate func play(using performer: HapticPerformer) {
        if pattern != nil { UnsupportedNotes.shared.add("SensoryFeedback: control-specific haptic pattern") }
        performer.perform(self)
    }

    public static func impact(weight: Weight = .medium, intensity: Double = 1) -> SensoryFeedback {
        var feedback = SensoryFeedback(kind: .impact)
        (feedback.weight, feedback.intensity) = (weight, intensity)
        return feedback
    }
    public static func impact(flexibility: Flexibility, intensity: Double = 1) -> SensoryFeedback {
        var feedback = SensoryFeedback(kind: .impact)
        (feedback.flexibility, feedback.intensity) = (flexibility, intensity)
        return feedback
    }

    public struct Weight: Hashable, Sendable {
        private enum Value { case light, medium, heavy }
        private let value: Value
        public static let light = Weight(value: .light), medium = Weight(value: .medium), heavy = Weight(value: .heavy)
    }
    public struct Flexibility: Hashable, Sendable {
        private enum Value { case rigid, solid, soft }
        private let value: Value
        public static let rigid = Flexibility(value: .rigid), solid = Flexibility(value: .solid), soft = Flexibility(value: .soft)
    }
}

/// Environment hook to the backend's haptic feedback.
public struct HapticPerformer: @unchecked Sendable {
    let perform: @MainActor (SensoryFeedback) -> Void
}

struct HapticPerformerKey: EnvironmentKey { static let defaultValue = HapticPerformer { _ in } }

extension EnvironmentValues {
    public var _haptics: HapticPerformer {
        get { self[HapticPerformerKey.self] }
        set { self[HapticPerformerKey.self] = newValue }
    }
}

struct _SensoryFeedbackModifier<T: Equatable>: ViewModifier {
    let trigger: T
    let feedback: @MainActor (T, T) -> SensoryFeedback?
    @Environment(\._haptics) private var haptics

    func body(content: Content) -> some View {
        let haptics = self.haptics
        let feedback = self.feedback
        content.onChange(of: trigger) { old, new in
            if let value = feedback(old, new) { value.play(using: haptics) }
        }
    }
}

extension View {
    public func sensoryFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T) -> some View {
        modifier(_SensoryFeedbackModifier(trigger: trigger) { _, _ in feedback })
    }

    public func sensoryFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T, condition: @escaping @MainActor (_ oldValue: T, _ newValue: T) -> Bool) -> some View {
        modifier(_SensoryFeedbackModifier(trigger: trigger) { condition($0, $1) ? feedback : nil })
    }

    public func sensoryFeedback<T: Equatable>(trigger: T, _ feedback: @escaping @MainActor (_ oldValue: T, _ newValue: T) -> SensoryFeedback?) -> some View {
        modifier(_SensoryFeedbackModifier(trigger: trigger, feedback: feedback))
    }
}

// MARK: - Submit scope

extension View {
    /// Submits inside the content don't trigger `onSubmit` actions outside it.
    public func submitScope(_ isBlocking: Bool = true) -> some View {
        transformEnvironment(\.submitAction) { if isBlocking { $0 = nil } }
    }
}

// MARK: - Find navigator (text editors)

struct FindDisabledKey: EnvironmentKey { static let defaultValue = false }
struct ReplaceDisabledKey: EnvironmentKey { static let defaultValue = false }
struct FindNavigatorKey: EnvironmentKey { static let defaultValue: Binding<Bool>? = nil }

extension EnvironmentValues {
    var findDisabled: Bool {
        get { self[FindDisabledKey.self] }
        set { self[FindDisabledKey.self] = newValue }
    }
    var replaceDisabled: Bool {
        get { self[ReplaceDisabledKey.self] }
        set { self[ReplaceDisabledKey.self] = newValue }
    }
    var findNavigatorPresented: Binding<Bool>? {
        get { self[FindNavigatorKey.self] }
        set { self[FindNavigatorKey.self] = newValue }
    }
}

public enum FindContext: Hashable, Sendable { case find, replace }

extension View {
    /// Shows or hides the find bar of text editors in the content.
    public func findNavigator(isPresented: Binding<Bool>) -> some View { environment(\.findNavigatorPresented, isPresented) }
    public func findDisabled(_ isDisabled: Bool = true) -> some View { environment(\.findDisabled, isDisabled) }
    /// The AppKit find bar's replace field follows the editor's editability; recorded only.
    public func replaceDisabled(_ isDisabled: Bool = true) -> some View { environment(\.replaceDisabled, isDisabled) }
}

// MARK: - Menu presentation details

private struct MenuOrderKey: EnvironmentKey { static let defaultValue = MenuOrder.automatic }

extension EnvironmentValues {
    public var menuOrder: MenuOrder {
        get { self[MenuOrderKey.self] }
        set { self[MenuOrderKey.self] = newValue }
    }
}

public enum MenuOrder: Hashable, Sendable { case automatic, priority, fixed }
public enum MenuActionDismissBehavior: Hashable, Sendable { case automatic, enabled, disabled }

private enum MenuActionDismissBehaviorKey: EnvironmentKey {
    static let defaultValue = MenuActionDismissBehavior.automatic
}

extension EnvironmentValues {
    var menuActionDismissBehavior: MenuActionDismissBehavior {
        get { self[MenuActionDismissBehaviorKey.self] }
        set { self[MenuActionDismissBehaviorKey.self] = newValue }
    }
}

extension View {
    /// macOS menus always list items in declaration order (priority ordering is an iOS layout).
    public func menuOrder(_ order: MenuOrder) -> some View { environment(\.menuOrder, order) }
    public func menuActionDismissBehavior(_ behavior: MenuActionDismissBehavior) -> some View {
        environment(\.menuActionDismissBehavior, behavior)
    }
}
