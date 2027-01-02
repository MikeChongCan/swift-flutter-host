import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Hosts one view hierarchy: owns the attribute graph, the render tree and the backend.
/// Backends (AppKit hosting view, headless test host, GTK window, ...) drive it with
/// `setProposedSize`, `update()` and by scheduling updates when `onNeedsUpdate` fires.
@MainActor
public final class ViewGraph: AttributeGraphDelegate {
    public let graph = AttributeGraph()
    public let tracer = UpdateTracer()
    public let renderer: Renderer
    /// Hover for every backend: hosts feed it the pointer (see `HoverTracker`).
    public private(set) var hoverTracker: HoverTracker!
    let rootSubgraph: Subgraph
    let sceneValues = SceneValues()
    var fileDialogs: [UUID: CheckedContinuation<[URL]?, Never>] = [:]
    let fontGeneration: Attribute<Int>
    @_spi(FlutterBackend) public func setFontGeneration(_ generation: Int) {
        fontGeneration.setValue(generation)
    }
    let safeAreas: Attribute<SafeAreas>
    private var systemAreas = SafeAreas()
    private var hasKeyboardBar = false
    private(set) var keyboardTarget: Attribute<KeyboardTarget?>?
    private var keyboardOutputs: _ViewOutputs?
    private let proposal: Attribute<ProposedViewSize>
    let environment: Attribute<EnvironmentValues>
    /// The host's scheme survives a temporary override from the root preference.
    private var systemScheme: ColorScheme
    private var rootOutputs: _ViewOutputs!
    private(set) var presentations: PresentationRegistry!
    private var layerOutputs: _ViewOutputs?
    private(set) var rootGeometry: Attribute<ViewGeometry>!
    private var setRoot: ((Any) -> Void)?
    private var beforeCommit: [@MainActor (Bool) -> Void] = []
    private var afterUpdate: [@MainActor () -> Void] = []
    private var isTornDown = false
    /// An update (or animation frame) is running.
    public private(set) var isUpdating = false

    // MARK: Transactions & animation state
    private var pendingTransaction = Transaction()
    /// Root transaction of the update in progress.
    private(set) var currentTransaction = Transaction()
    /// Incremented once per update pass (used by `.animation(_:value:)` change detection).
    private(set) var updateSequence = 0
    /// Time source for animations (seconds). Hosts may replace it (tests use a manual clock).
    public var clock: () -> Double = { ProcessInfo.processInfo.systemUptime } {
        didSet {
            renderer.clock = clock
            hoverTracker.clock = clock
        }
    }
    var now: Double { clock() }
    /// Source attribute advanced on every animation frame while `Animatable` values interpolate.
    private(set) var animationTime: Attribute<Double>!
    /// `focusedValue` registrations and the focused view (see `FocusedValuesCenter`).
    let focusedValueRegistry = FocusedValueRegistry()
    /// `onModifierKeysChanged` registrations and the last reported modifier keys.
    var modifierKeysObservers: [ObjectIdentifier: ModifierKeysObserver] = [:]
    var currentModifierFlags: EventModifiers = []
    private var activeAnimators = 0

    /// Called when animations need display-synchronized frames; the host should call
    /// `renderAnimationFrame()` once per display refresh until `hasActiveAnimations` is false.
    public var onNeedsAnimationFrame: (() -> Void)?
    public var hasActiveAnimations: Bool { activeAnimators > 0 || renderer.hasActiveAnimations }

    func animatorStarted() { activeAnimators += 1 }
    func animatorStopped() { activeAnimators = max(0, activeAnimators - 1) }

    /// Called when the graph has pending work; the host should call `update()` soon (e.g. before
    /// the run loop sleeps). Not called for changes made during `update()`.
    public var onNeedsUpdate: (() -> Void)?

    // For the UIKit module, whose windows and services belong to no view.
    private struct Weak { weak var graph: ViewGraph? }
    private static var graphs: [Weak] = []
    /// The windows on screen, the newest last.
    public static var _live: [ViewGraph] { graphs.compactMap(\.graph).filter { !$0.isTornDown && $0._isWindow } }
    /// False for a part of a window with a graph of its own (a toolbar item).
    public let _isWindow: Bool
    /// Called for each new window before its views are made.
    public static var _willShowWindow: (@MainActor (ViewGraph) -> Void)?
    public var _backend: (any RenderBackend)? { renderer.backend }
    public var _environment: EnvironmentValues { environment.peekValue ?? EnvironmentValues() }
    /// The `UIWindow` of this graph.
    public var _window: AnyObject?

    // A background launch must construct the app and its delegate, but has no
    // scene to connect, display, or restore. Scope this to the host's factory.
    private static var backgroundLaunch = false
    @_spi(FlutterBackend) public static func forBackgroundTask(_ make: () -> ViewGraph) -> ViewGraph {
        let old = backgroundLaunch
        backgroundLaunch = true
        defer { backgroundLaunch = old }
        return make()
    }

    public init<Root: View>(rootView: Root, backend: any RenderBackend, environment: EnvironmentValues = EnvironmentValues(), proposedSize: ProposedViewSize = .unspecified, _isWindow: Bool = true) {
        self._isWindow = _isWindow && !Self.backgroundLaunch
        rootSubgraph = Subgraph(graph: graph)
        renderer = Renderer(backend: backend, tracer: tracer)
        let clock = self.clock
        hoverTracker = HoverTracker(renderer: renderer, tracer: tracer, clock: clock)
        renderer.onContentChange = { [unowned hoverTracker] in hoverTracker!.contentChanged() }
        proposal = Attribute(rootSubgraph, value: proposedSize, isEqual: { $0 == $1 })
        fontGeneration = Attribute(rootSubgraph, value: 0, isEqual: { $0 == $1 })
        safeAreas = Attribute(rootSubgraph, value: SafeAreas(), isEqual: { $0 == $1 })
        var rootEnvironment = environment
        if Self.backgroundLaunch { rootEnvironment.scenePhase = .background }
        rootEnvironment.interfaceFamily = backend.interfaceFamily
        rootEnvironment.automaticButtonStyle = backend.automaticButtonStyle
        rootEnvironment[DefaultTextFontKey.self] = backend.defaultTextFont
        rootEnvironment.dimsDisabledContent = backend.dimsDisabledContent
        rootEnvironment.labelColors = backend.labelColors
        let externalEventWindow = ExternalEventWindow()
        rootEnvironment.externalEventWindow = externalEventWindow
        CornerRule.isApple = backend.drawsAppleCorners
        rootEnvironment.openURL = OpenURLAction(system: { [weak backend] url, prefersInApp, completion in
            if let backend { backend.openURL(url, prefersInApp: prefersInApp, completion: completion) } else { completion(false) }
        })
        rootEnvironment._share = ShareAction { [weak backend] items in backend?.share(items) }
        rootEnvironment._pasteboard = PasteboardWriter { [weak backend] items in backend?.writeToPasteboard(items) }
        Pasteboard.general.backend = backend
        TextMeasurer.backend = backend
        ImageDecoder.backend = backend
        rootEnvironment._haptics = HapticPerformer { [weak backend] feedback in backend?.performHapticFeedback(feedback) }
        #if canImport(UniformTypeIdentifiers)
        rootEnvironment._pasteboardReader = PasteboardReader { [weak backend] in backend?.readPasteboard() ?? [] }
        #endif
        rootEnvironment._imageDecoder = ImageDecoder { [weak backend] data, scale in
            backend?.decodeImage(data, scale: scale).map { Image(_platformImage: $0) }
        }
        rootEnvironment._filePreview = FilePreviewPresenter { [weak backend] file, completion in
            if let backend { backend.previewFile(file, completion: completion) } else { completion(false) }
        }
        #if canImport(UniformTypeIdentifiers)
        rootEnvironment._mediaPicker = MediaPickerPresenter { [weak backend] request, completion in
            if let backend { backend.presentMediaBatch(request, completion: completion) } else { completion(nil) }
        }
        #endif
        rootEnvironment._fileDialogs = FileDialogPresenter(backend: backend) { [weak backend] request, dismiss, completion in
            guard let backend else { dismiss(); completion(nil); return }
            backend.presentFileDialog(request, onDismiss: dismiss, completion: completion)
        }
        systemScheme = rootEnvironment.colorScheme
        rootEnvironment.compactRoot()
        self.environment = Attribute(rootSubgraph, value: rootEnvironment)
        externalEventWindow.graph = self
        graph.delegate = self
        animationTime = Attribute(rootSubgraph, value: 0, isEqual: { $0 == $1 })
        graph.willChangeSource = { [unowned self] in
            if !Transaction.current.isEmpty { pendingTransaction.merge(Transaction.current) }
        }

        // A host can supply a root view directly, without AppRuntime.prepare.
        // Finish its delegate launch before exposing the first window.
        if _isWindow { AppRuntime.finishLaunching() }
        Self.graphs = Self.graphs.filter { $0.graph != nil } + [Weak(graph: self)]
        if self._isWindow { Self._willShowWindow?(self) }

        let root = Attribute<Root>(rootSubgraph, value: rootView)
        root.label = "root view"
        setRoot = { value in root.setValue(value as! Root) }

        let geometry = Attribute<ViewGeometry>(rootSubgraph, isEqual: { $0 == $1 })
        geometry.label = "root geometry"
        rootGeometry = geometry
        var inputs = _ViewInputs(
            host: self,
            subgraph: rootSubgraph,
            environment: self.environment,
            geometry: geometry,
            safeAreas: self.safeAreas,
            render: _RenderInputs(parent: renderer.root, origin: nil),
            depth: 0,
            path: ViewPath(typeName(Root.self)),
            stackAxis: nil,
            modifierContent: nil
        )
        presentations = PresentationRegistry(subgraph: rootSubgraph)
        let phone = rootEnvironment.interfaceFamily == .phone
        if phone {
            keyboardTarget = Attribute(rootSubgraph, value: nil, isEqual: { $0?.field === $1?.field })
            inputs = inputs.requesting(NavigationBackKey.self)
        }
        let rootInputs = inputs.requesting(NavigationTitleKey.self).requesting(NavigationSubtitleKey.self)
            .requesting(ToolbarItemsKey.self).requesting(NavigationChromeKey.self)
            .requesting(WindowConfigurationKey.self).requesting(PreferredColorSchemeKey.self)
        rootOutputs = Root._makeView(view: _GraphValue(root), inputs: rootInputs)
        if phone { installBackPreference(rootOutputs, in: rootSubgraph) }
        let titleAttribute = rootOutputs.preferences.attribute(for: NavigationTitleKey.self, in: rootSubgraph)
        let titleObserver = Attribute<String?>(rootSubgraph, isEqual: { $0 == $1 }) { titleAttribute?.value?.plainString }
        titleObserver.onChange = { [unowned self] title in
            enqueueAfterUpdate { [unowned self] in navigationTitle = title }
        }
        titleObserver.isEager = true

        let subtitleAttribute = rootOutputs.preferences.attribute(for: NavigationSubtitleKey.self, in: rootSubgraph)
        let subtitleObserver = Attribute<String?>(rootSubgraph, isEqual: { $0 == $1 }) { subtitleAttribute?.value }
        subtitleObserver.onChange = { [unowned self] subtitle in
            enqueueAfterUpdate { [unowned self] in navigationSubtitle = subtitle }
        }
        subtitleObserver.isEager = true

        // Window toolbar (items from `.toolbar`, chrome from navigation containers).
        let itemsAttribute = rootOutputs.preferences.attribute(for: ToolbarItemsKey.self, in: rootSubgraph)
        let chromeAttribute = rootOutputs.preferences.attribute(for: NavigationChromeKey.self, in: rootSubgraph)
        let toolbarObserver = Attribute<WindowToolbar>(rootSubgraph, isEqual: { $0 == $1 }) {
            WindowToolbar(items: itemsAttribute?.value ?? [], chrome: chromeAttribute?.value ?? NavigationChrome())
        }
        toolbarObserver.onChange = { [unowned self] toolbar in
            enqueueAfterUpdate { [unowned self] in windowToolbar = toolbar }
        }
        toolbarObserver.isEager = true

        // Window behavior set by views (`windowResizeBehavior`, `navigationDocument`, ...).
        let windowAttribute = rootOutputs.preferences.attribute(for: WindowConfigurationKey.self, in: rootSubgraph)
        let preferences = rootOutputs.preferences
        let windowObserver = Attribute<WindowConfiguration>(rootSubgraph, isEqual: { $0 == $1 }) {
            var configuration = windowAttribute?.value ?? WindowConfiguration()
            if let choice = preferences.value(for: PreferredColorSchemeKey.self) { configuration.preferredColorScheme = choice }
            return configuration
        }
        windowObserver.onChange = { [unowned self] configuration in
            enqueueAfterUpdate { [unowned self] in
                windowConfiguration = configuration
                guard phone else { return }
                var values = _environment
                let scheme = configuration.preferredColorScheme ?? systemScheme
                guard values.colorScheme != scheme else { return }
                values.colorScheme = scheme
                values.compactRoot()
                self.environment.setValue(values)
            }
        }
        windowObserver.isEager = true

        // Presentation layer (sheets, alerts, popovers, menus) above the root, covering the window.
        let layerGeometry = Attribute<ViewGeometry>(rootSubgraph, isEqual: { $0 == $1 })
        var layerInputs = inputs
        layerInputs.geometry = layerGeometry
        layerInputs.path = ViewPath("PresentationLayer")
        let layer = _PresentationLayer._makeView(view: _GraphValue(Attribute(rootSubgraph, value: _PresentationLayer())), inputs: layerInputs)
        layerOutputs = layer
        if let keyboardTarget {
            let items = keyboardTarget.map(rootSubgraph) { target -> [ToolbarEntry] in
                guard let target, !target.environment.isDestroyed else { return [] }
                return target.environment.value.keyboardItems
            }
            // A field can depend on the safe area (GeometryReader, sheets).
            // Publish visibility between layout passes to avoid a cycle.
            let visible = items.map(rootSubgraph, isEqual: { $0 == $1 }) { !$0.isEmpty }
            visible.onChange = { [weak self] shown in
                self?.enqueueBeforeCommit { [weak self] _ in
                    self?.hasKeyboardBar = shown
                    self?.updateSafeAreas()
                }
            }
            visible.isEager = true
            let areas = self.safeAreas
            var bar = layerInputs
            bar.path = ViewPath("KeyboardBar")
            bar.geometry = Attribute(rootSubgraph, isEqual: { $0 == $1 }) {
                let window = layerGeometry.value.size
                let inset = areas.value.combined.physical(inputs.host.hostLayoutDirection)
                let size = CGSize(width: max(0, window.width - inset.horizontal), height: KeyboardBar.height)
                return ViewGeometry(origin: CGPoint(x: inset.leading, y: window.height - inset.bottom),
                                    size: size, proposal: ProposedViewSize(size))
            }
            keyboardOutputs = KeyboardBar._makeView(view: _GraphValue(inputs.constant(KeyboardBar(items: items))), inputs: bar)
        }
        let layout = rootOutputs.layout
        let proposal = self.proposal
        let rootLayoutForLayer = layout
        layerGeometry.setRule {
            let proposed = proposal.value
            let size = proposed.replacingUnspecifiedDimensions(by: rootLayoutForLayer.value.sizeThatFits(proposed))
            return ViewGeometry(origin: .zero, size: size, proposal: ProposedViewSize(size))
        }
        let areas = self.safeAreas
        let environment = self.environment
        geometry.setRule {
            let insets = areas.value.combined.physical(environment.value.layoutDirection)
            let proposed = proposal.value.inset(by: insets)
            let size = layout.value.sizeThatFits(proposed)
            // Like NSHostingView, the root is centered in the space it was offered.
            let container = proposed.replacingUnspecifiedDimensions(by: size)
            return ViewGeometry(
                origin: CGPoint(
                    x: insets.leading + ((container.width - size.width) / 2).rounded(),
                    y: insets.top + ((container.height - size.height) / 2).rounded()
                ),
                size: size,
                proposal: proposed
            )
        }
    }

    public func setRootView<Root: View>(_ rootView: Root) {
        setRoot?(rootView)
    }

    /// The size the host currently offers the root view.
    public var proposedSize: ProposedViewSize { proposal.peekValue ?? .unspecified }

    // Read through the graph so edge calculations track host changes even for a fixed-size child.
    var hostProposal: ProposedViewSize { proposal.value }
    var hostLayoutDirection: LayoutDirection { environment.value.layoutDirection }

    /// Scene observers need a tracked read, unlike the snapshot used by platform services.
    var sceneEnvironment: EnvironmentValues { environment.value }

    public func setProposedSize(_ size: ProposedViewSize) {
        proposal.setValue(size)
    }

    public func setSafeAreaInsets(container: EdgeInsets, keyboard: EdgeInsets) {
        systemAreas = SafeAreas(container: container, keyboard: keyboard)
        updateSafeAreas()
    }

    private func updateSafeAreas() {
        var areas = systemAreas
        if hasKeyboardBar { areas.keyboard.bottom = areas.combined.bottom + KeyboardBar.height }
        safeAreas.setValue(areas)
    }

    public func setEnvironment(_ transform: (inout EnvironmentValues) -> Void) {
        var values = environment.peekValue ?? EnvironmentValues()
        let phone = values.interfaceFamily == .phone
        if phone { values.colorScheme = systemScheme }
        transform(&values)
        if phone {
            systemScheme = values.colorScheme
            if let scheme = windowConfiguration.preferredColorScheme { values.colorScheme = scheme }
        }
        values.compactRoot()
        environment.setValue(values)
    }

    /// The root view's size for a proposal (does not affect the current layout).
    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        AnyAttribute.withoutDependencies {
            let insets = safeAreas.value.combined
            let size = rootOutputs.layout.value.sizeThatFits(proposal.inset(by: insets))
            return CGSize(width: size.width + insets.horizontal, height: size.height + insets.vertical)
        }
    }

    public var rootFrame: CGRect { AnyAttribute.withoutDependencies { rootGeometry.value.frame } }

    public var needsUpdate: Bool { graph.hasPendingUpdates || renderer.hasPendingChanges || !afterUpdate.isEmpty }

    /// Brings the graph up to date, commits render changes, then runs deferred actions
    /// (onAppear, onChange, ...). Repeats while actions caused further changes.
    public func update() {
        // Never re-entered: a platform callback during a commit (AppKit resizing the host in the
        // layout pass of the commit's Core Animation transaction) asks for the next turn instead.
        if isUpdating {
            onNeedsUpdate?()
            return
        }
        isUpdating = true
        defer { isUpdating = false }
        guard !isTornDown else { return }
        var passes = 0
        renderer.schedule = { [unowned self] action in afterUpdate.append(action) }
        repeat {
            currentTransaction = pendingTransaction
            pendingTransaction = Transaction()
            updateSequence += 1
            renderer.transaction = currentTransaction
            // Keep one transaction and animation sequence for the whole layout.
            graph.update()
            for pass in 1...8 {
                guard !beforeCommit.isEmpty else { break }
                let changes = beforeCommit
                beforeCommit.removeAll()
                AnyAttribute.withoutDependencies {
                    for change in changes { change(pass == 8) }
                }
                graph.update()
                if pass == 8 {
                    // Commit the tallest reservation and discard further feedback.
                    beforeCommit.removeAll()
                    runtimeWarning("Navigation bar preferences did not settle after 8 passes.")
                }
            }
            renderer.commit()
            currentTransaction = Transaction()
            renderer.transaction = Transaction()
            let actions = afterUpdate
            afterUpdate.removeAll()
            AnyAttribute.withoutDependencies {
                for action in actions { action() }
            }
            passes += 1
        } while (graph.hasPendingUpdates || !afterUpdate.isEmpty) && passes < 16
        refreshCanGoBack()
        if passes == 16 {
            runtimeWarning("View graph did not settle after 16 passes; an onChange/onAppear handler is probably updating state every time.")
        }
        if hasActiveAnimations { onNeedsAnimationFrame?() }
    }

    /// Advances animations to `clock()`: re-evaluates `Animatable` views and interpolates render
    /// properties. Call once per display frame while `hasActiveAnimations`.
    public func renderAnimationFrame() {
        guard !isTornDown else { return }
        guard !isUpdating else { return }
        let time = now
        if activeAnimators > 0 {
            // State changed by events since the last update (e.g. a hover) is applied in its own
            // update first, in its own transaction; advancing animators must not run inside that
            // transaction, or their per-frame values would be animated again by the renderer.
            if graph.hasPendingUpdates { update() }
            animationTime.setValue(time)
            update()
        }
        isUpdating = true
        renderer.tick(at: time)
        isUpdating = false
        let actions = afterUpdate
        afterUpdate.removeAll()
        if !actions.isEmpty {
            AnyAttribute.withoutDependencies { for action in actions { action() } }
            if needsUpdate { update() }
        }
    }

    func enqueueBeforeCommit(_ action: @escaping @MainActor (Bool) -> Void) {
        beforeCommit.append(action)
    }

    func enqueueAfterUpdate(_ action: @escaping @MainActor () -> Void) {
        afterUpdate.append(action)
        if !isUpdating { onNeedsUpdate?() }
    }

    public func graphNeedsUpdate(_ graph: AttributeGraph) {
        if !isUpdating { onNeedsUpdate?() }
    }

    /// Called with the root's `.navigationTitle` (hosts use it for the window title). Setting it
    /// immediately delivers the current title.
    public var onNavigationTitleChange: ((String?) -> Void)? {
        didSet { onNavigationTitleChange?(navigationTitle) }
    }

    /// Called with the window toolbar (items and navigation chrome) whenever it changes; setting
    /// it delivers the current toolbar.
    public var onToolbarChange: ((WindowToolbar) -> Void)? {
        didSet { onToolbarChange?(windowToolbar) }
    }

    public private(set) var windowToolbar = WindowToolbar() {
        didSet { if windowToolbar != oldValue { onToolbarChange?(windowToolbar) } }
    }

    /// Called when views change window behavior (resizing, represented document, background, ...).
    public var onWindowConfigurationChange: ((WindowConfiguration) -> Void)? {
        didSet { onWindowConfigurationChange?(windowConfiguration) }
    }

    public private(set) var windowConfiguration = WindowConfiguration() {
        didSet { if windowConfiguration != oldValue { onWindowConfigurationChange?(windowConfiguration) } }
    }

    /// Called with the root's `.navigationSubtitle` (the window subtitle).
    public var onNavigationSubtitleChange: ((String?) -> Void)? {
        didSet { onNavigationSubtitleChange?(navigationSubtitle) }
    }

    public private(set) var navigationSubtitle: String? {
        didSet { if navigationSubtitle != oldValue { onNavigationSubtitleChange?(navigationSubtitle) } }
    }

    /// The root's current `.navigationTitle`.
    public private(set) var navigationTitle: String? {
        didSet { if navigationTitle != oldValue { onNavigationTitleChange?(navigationTitle) } }
    }

    /// Whether a `_windowCover` (an app's lock screen) hides the window: keys and shortcuts don't reach what's under it.
    public var isCovered: Bool { presentations.isCovered }

    /// Dismisses the top-most presentation (Escape key). Returns true if one was dismissed.
    @discardableResult
    public func dismissTopPresentation() -> Bool {
        guard let top = presentations.top, top.kind != .windowCover else { return false }
        top.interactiveDismiss()
        return true
    }

    /// Finds a control with a matching keyboard shortcut and triggers it. Returns true if handled.
    @discardableResult
    public func performKeyboardShortcut(_ shortcut: KeyboardShortcut) -> Bool {
        guard !isCovered else { return false }
        return performShortcut(shortcut, in: renderer.root)
    }

    private func performShortcut(_ shortcut: KeyboardShortcut, in root: RenderNode) -> Bool {
        func visit(_ node: RenderNode) -> Bool {
            if node.actions.keyboardShortcut?() == shortcut, let action = node.actions.primary {
                action()
                return true
            }
            for child in node.children where visit(child) { return true }
            return false
        }
        return visit(root)
    }

    /// Hardware input follows the focused view's ancestry. Shortcuts are available
    /// throughout the front presentation, including when nothing has focus.
    public func handleHardwareKey(_ press: KeyPress, focused: RenderNode?) -> Bool {
        // Background interaction passes touches through a sheet, but
        // hardware shortcuts still belong to the front presentation.
        func front(in node: RenderNode) -> RenderNode? {
            if node.accessibility?.isHidden == true { return nil }
            for child in node.children.reversed() {
                if let presentation = front(in: child) { return presentation }
            }
            return node.actions.sheetDrag != nil || node.accessibility?.traits.contains(.isModal) == true ? node : nil
        }
        let scope = front(in: renderer.root) ?? renderer.root
        if let focused {
            if focused.accessibility?.isDisabled == true { return false }
            if case .textField(let field) = focused.content, !field.isEnabled { return false }
            var path: [RenderNode] = []
            var current: RenderNode? = focused
            while let node = current {
                path.append(node)
                if node === scope { break }
                current = node.parent
            }
            guard path.last === scope else { return false }
            // An onKeyPress inside a focusable modifier is part of that control.
            func inside(_ node: RenderNode) -> Bool {
                for child in node.children.reversed() {
                    if child.accessibility?.isDisabled == true { continue }
                    if case .effect(.focusable) = child.content { continue }
                    if inside(child) || child.actions.keyPress?(press) == .handled { return true }
                }
                return false
            }
            if inside(focused) { return true }
            for node in path where node.actions.keyPress?(press) == .handled { return true }
            if case .textField = focused.content,
               press.modifiers.intersection([.command, .control, .option]).isEmpty,
               press.key != .escape { return false }
        }
        guard press.phase == .down else { return false }
        let shortcut = KeyboardShortcut(press.key, modifiers: press.modifiers)
        if performShortcut(shortcut, in: scope) { return true }
        // A sheet can offer scene commands, but keeps plain keys (including Escape) for its own controls.
        if let top = presentations.top,
           top.kind != .sheet || press.modifiers.intersection([.command, .control, .option]).isEmpty { return false }
        return performCommandShortcut(shortcut)
    }

    /// Routes a key press to `onKeyPress` handlers, innermost (last in tree order) first. Returns
    /// true if a handler handled it.
    @discardableResult
    public func handleKeyPress(_ press: KeyPress) -> Bool {
        guard !isCovered else { return false }
        var handlers: [@MainActor (KeyPress) -> KeyPress.Result] = []
        func visit(_ node: RenderNode) {
            if let handler = node.actions.keyPress { handlers.append(handler) }
            for child in node.children { visit(child) }
        }
        visit(renderer.root)
        for handler in handlers.reversed() where handler(press) == .handled { return true }
        return false
    }

    /// Edit > Paste: offers the providers to the innermost `onPasteCommand` handler.
    @discardableResult
    public func handlePaste(_ providers: [AnyObject], types: [String]) -> Bool {
        var handler: (@MainActor ([AnyObject]) -> Void)?
        func visit(_ node: RenderNode) {
            if let paste = node.actions.paste, !Set(node.actions.pasteTypes).isDisjoint(with: types) { handler = paste }
            for child in node.children { visit(child) }
        }
        visit(renderer.root)
        guard let handler else { return false }
        handler(providers)
        return true
    }

    // Rules can refer to other attributes in the same subgraph. Break those links and
    // cancel owned work even when the host goes away without an explicit tearDown.
    isolated deinit {
        cancelFileDialogs()
        // No next frame can deliver an animation completion or start a transaction.
        renderer.schedule = { _ in }
        graph.willChangeSource = nil
        rootSubgraph.destroy()
        // Queued attributes own the graph. Drain the destroyed entries without evaluating rules.
        if graph.liveAttributeCount == 0 && graph.hasPendingUpdates { graph.update() }
    }

    /// Destroys the hierarchy (runs onDisappear, removes platform views).
    public func tearDown() {
        guard !isTornDown else { return }
        notifyFocusObserver(nil)
        sceneValues.close()
        rootSubgraph.destroy()
        renderer.commit()
        isTornDown = true
        cancelFileDialogs()
        let actions = afterUpdate
        afterUpdate.removeAll()
        AnyAttribute.withoutDependencies {
            for action in actions { action() } // onDisappear
        }
    }
}
