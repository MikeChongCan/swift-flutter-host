import CHost
import Foundation
@_spi(FlutterBackend) import _SwiftUICore
#if os(Android)
@_spi(Host) import SwiftUIUIKit
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// One Flutter isolate showing one view graph. Every function runs inside a call from Dart (see `Calls`), except `mustWake`.
@MainActor
public final class Session {
    public enum Phase: Int32 {
        case active = 0, inactive, background
        var value: ScenePhase { self == .active ? .active : self == .inactive ? .inactive : .background }
    }

    /// Makes the graph of the app's scene. The app sets it before Dart attaches; the number is Dart's choice of a scene.
    public static var makeScene: (@MainActor (_ scene: Int32, _ backend: any RenderBackend) -> ViewGraph)?
    static var current: Session?

    let id: Int32
    let backend: FlutterBackend
    let graph: ViewGraph
    private(set) var field: FocusedField?
    private var focusedNode: Int32?
    private var answer: (field: Int32, answer: FocusedField.Answer)?
    /// Changes for Dart, in order. They stay here until a call hands them over, also from a hidden step.
    private var batch: [UInt8]?
    private var clock: Double
    private var frameNumber: UInt32 = 0
    #if os(Android)
    private var hasUpdatedGraph = false
    #endif
    private var isVisible: Bool
    /// Dart knows that a frame is wanted and has not made it yet.
    private var isFrameRequested = false
    private var size: CGSize
    private var container = EdgeInsets(), keyboard = EdgeInsets()
    private var isDark = false, isRTL = false
    private var typeSize = DynamicTypeSize.large
    private var handledBack = false
    private var handledKey = false
    let transfer = SessionTransfer()
    private var opening: [URL] = []
    var canDeliverShare: Bool { frameNumber != 0 && !graph.needsUpdate }
    private var lastSequence: Int64 = 0
    var stats = sf_session_stats()

    init(
        id: Int32, measurer: TextMeasuring, images: [String: CatalogImage] = [:], size: CGSize, pixelRatio: CGFloat, time: Double, phase: Phase,
        makeGraph: (any RenderBackend) -> ViewGraph
    ) {
        self.id = id
        self.size = size
        isVisible = phase != .background
        clock = time
        backend = FlutterBackend(measurer: measurer, images: images)
        backend.textEnvironment.pixelRatio = pixelRatio
        #if os(Android)
        sf_startup_mark("swift_graph_create_begin")
        #endif
        graph = makeGraph(backend)
        #if os(Android)
        sf_startup_mark("swift_graph_create_end")
        #endif
        graph.setProposedSize(ProposedViewSize(size))
        let classes = Self.sizeClasses(for: size)
        graph.setEnvironment {
            #if !os(Android)
            $0.scenePhase = phase.value
            #endif
            $0.displayScale = pixelRatio
            $0.horizontalSizeClass = classes.horizontal
            $0.verticalSizeClass = classes.vertical
        }
        #if os(Android)
        UIWindow.setPhase(phase.value, in: graph)
        #endif
        // Weak: the app may keep something of the graph after the session has ended.
        graph.clock = { [weak self] in self?.clock ?? sf_monotonic_time() }
        backend.unsupported = { [weak self] name, place, isNew in
            self?.stats.unsupported += 1
            // Every use counts; the log has each name once, with the first place.
            if isNew { HostLog.write("unsupported \(name) at \(place ?? "?")") }
        }
    }

    func tearDown() {
        // A task or a system completion may retain a backend after its window.
        backend.sessionEnded = true
        backend.screenUpdate = nil
        #if os(Android)
        UIWindow.disconnect(from: graph)
        #endif
        // An escaped backend must never measure with a retired isolate's callback.
        (backend.measurer as? DartTextMeasurer)?.close()
        field = nil
        graph.graph.handlingEvent { transfer.cancel() }
        graph.tearDown()
        // Dart does not listen any more.
        if backend.hasServices { HostLog.write("error: service requests at the end of a session are lost") }
    }

    // MARK: Steps

    /// Set, but no update of the graph has shown it to the app.
    private var isPhaseUnseen = false
    private var wantsFrame: Bool { isVisible && (graph.needsUpdate || graph.hasActiveAnimations || backend.hasReplacements) }

    /// For the record that goes to Dart.
    func requestFrame() -> Bool {
        isFrameRequested = wantsFrame
        return isFrameRequested
    }

    /// Something happened outside of a call from Dart that Dart must know.
    var mustWake: Bool { (wantsFrame && !isFrameRequested) || (field?.hasUnseenWrite ?? false) || backend.hasServices }

    /// The only place where the graph updates (plan, rule 8).
    private func step(at time: Double) {
        // A frame's timestamp is the time of its vsync, a little ahead of now; the hidden step reads the time itself.
        clock = max(clock, time)
        isPhaseUnseen = false
        frameNumber &+= 1
        backend.frameTime = clock
        if graph.needsUpdate {
            #if os(Android)
            let first = !hasUpdatedGraph
            if first { sf_startup_mark("swift_graph_first_update_begin") }
            #endif
            graph.update()
            #if os(Android)
            if first {
                hasUpdatedGraph = true
                sf_startup_mark("swift_graph_first_update_end")
                if graph._isWindow && !sf_scene_ready() {
                    UnsupportedNotes.shared.add("cannot deliver Android scene entries")
                }
            }
            #endif
        }
        transfer.deliverShares()
        if !opening.isEmpty {
            let urls = opening
            opening.removeAll()
            if !AppRuntime.handleOpenURLs(urls) { HostLog.write("No view handles the incoming link") }
        }
        if graph.hasActiveAnimations { graph.renderAnimationFrame() }
        backend.stepReplacements()
        backend.reportWindow(of: graph)
        if let removed = focusedNode, backend.node(removed) == nil {
            focusedNode = nil
            graph.setFocusedNode(nil)
        }
        if let removed = field?.id, backend.node(removed) == nil {
            field = nil
            backend.focusedField = nil
        }
        guard let changes = backend.takeBatch(session: id, frame: frameNumber) else { return }
        if batch == nil { batch = changes } else { batch?.append(contentsOf: changes) }
        #if os(Android)
        if frameNumber == 1 { sf_startup_mark("swift_first_batch") }
        #endif
    }

    func setMetrics(_ metrics: sf_view_metrics) {
        let rtl = metrics.is_rtl != 0, dark = metrics.is_dark != 0
        let dynamicType = DynamicTypeSize(fontScale: metrics.font_scale)
        func logical(_ edges: sf_insets) -> EdgeInsets {
            EdgeInsets(top: edges.top, leading: rtl ? edges.right : edges.left,
                       bottom: edges.bottom, trailing: rtl ? edges.left : edges.right)
        }
        let padding = logical(metrics.container), input = logical(metrics.keyboard)
        if padding != container || input != keyboard {
            container = padding
            keyboard = input
            graph.setSafeAreaInsets(container: padding, keyboard: input)
        }
        if dark != isDark || rtl != isRTL || typeSize != dynamicType {
            isDark = dark
            isRTL = rtl
            typeSize = dynamicType
            backend.textEnvironment.isRightToLeft = rtl
            backend.textEnvironment.dynamicTypeSize = dynamicType
            graph.setEnvironment {
                $0.layoutDirection = rtl ? .rightToLeft : .leftToRight
                $0.colorScheme = dark ? .dark : .light
                $0.dynamicTypeSize = dynamicType
            }
        }
    }

    func backPreview(phase: Double, fraction: Double, fromRight: Bool) {
        graph.graph.handlingEvent {
            switch phase {
            case 0:
                handledBack = graph.beginBackPreview(fromRight: fromRight)
                if handledBack { graph.updateBackPreview(fraction) }
            case 1: graph.updateBackPreview(fraction)
            case 2, 3: graph.endBackPreview(commit: phase == 3)
            default: HostLog.write("error: invalid back gesture phase")
            }
        }
    }

    func handleBack() {
        handledBack = graph.graph.handlingEvent { graph.handleBack() }
    }

    func takeBackAnswer() -> Bool {
        defer { handledBack = false }
        return handledBack
    }

    func takeKeyAnswer() -> Bool {
        defer { handledKey = false }
        return handledKey
    }

    func openLink(_ text: String, initial: Bool = false) {
        // Android's initial route describes the original intent even when a
        // different intent brought this task back. New pushes are never deduplicated.
        if initial && graph.hasRestoredScene { return }
        guard let url = URL(string: text), url.scheme != nil else {
            HostLog.write("error: incoming link needs a valid URL with a scheme")
            return
        }
        if frameNumber == 0 || graph.needsUpdate {
            opening.append(url)
        } else if !AppRuntime.handleOpenURLs([url]) {
            HostLog.write("No view handles the incoming link")
        }
    }

    func key(node: Int32, scalar: Double, modifiers: Double, phase: Double, characters: String) {
        guard let bits = Int(exactly: modifiers), (0...15).contains(bits),
              let action = Int(exactly: phase), [1, 2, 4].contains(action) else { return }
        let flags = EventModifiers(rawValue: bits)
        // A physical modifier can change on its own, without a KeyEquivalent or any focused view.
        if scalar == -1 {
            graph.graph.handlingEvent { graph.receiveModifierFlags(flags) }
            return
        }
        guard let value = UInt32(exactly: scalar), let symbol = Unicode.Scalar(value) else { return }
        let focus = backend.node(node)
        guard node == 0 || focus != nil else { return }
        let press = KeyPress(key: KeyEquivalent(Character(symbol)), characters: characters,
                             modifiers: flags, phase: KeyPress.Phases(rawValue: action))
        handledKey = graph.graph.handlingEvent {
            graph.receiveModifierFlags(flags)
            return graph.handleHardwareKey(press, focused: focus)
        }
    }

    func frame(time: Double, size: CGSize, pixelRatio: CGFloat) {
        isFrameRequested = false
        let previousClasses = Self.sizeClasses(for: self.size)
        let classes = Self.sizeClasses(for: size)
        if size != self.size {
            self.size = size
            graph.setProposedSize(ProposedViewSize(size))
        }
        let scaleChanged = backend.textEnvironment.pixelRatio != pixelRatio
        if scaleChanged {
            backend.textEnvironment.pixelRatio = pixelRatio
        }
        if classes != previousClasses || scaleChanged {
            graph.setEnvironment {
                $0.horizontalSizeClass = classes.horizontal
                $0.verticalSizeClass = classes.vertical
                $0.displayScale = pixelRatio
            }
        }
        #if os(Android)
        UIWindow.updateKeyboard(in: graph, bottom: keyboard.bottom)
        #endif
        step(at: time)
    }

    private static func sizeClasses(for size: CGSize) -> (horizontal: UserInterfaceSizeClass, vertical: UserInterfaceSizeClass) {
        // Match the native Android host and classify the hosted viewport, including split windows.
        (size.width < 600 ? .compact : .regular, size.height < 480 ? .compact : .regular)
    }

    func setLocale(_ tag: String) {
        let deviceLocale = Locale(identifier: tag)
        #if !canImport(ObjectiveC)
        _AppLocale._setHostLocale(deviceLocale)
        #endif
        let locale = _AppLocale.locale ?? deviceLocale
        backend.textEnvironment.locale = locale.identifier
        graph.setEnvironment {
            $0.locale = locale
            $0.calendar.locale = locale
        }
        if isVisible { graph._environment._preparePhoneDateLabels() }
    }

    func followTimeZone() {
        let defaults = EnvironmentValues()
        graph.setEnvironment {
            $0.timeZone = defaults.timeZone
            $0.calendar = defaults.calendar
            $0.calendar.locale = $0.locale
        }
        if isVisible { graph._environment._preparePhoneDateLabels(reset: true) }
    }

    /// The app sees every phase in its order, as on iOS: active, inactive, background, inactive, active. A platform can send two of them
    /// without a frame between; then the first is shown to the app here. Leaving the visible state always updates once more, because no
    /// frame follows: apps save in `onChange(of: scenePhase)`.
    func setPhase(_ phase: Phase) {
        if isPhaseUnseen { step(at: sf_monotonic_time()) }
        if phase != .active { graph.graph.handlingEvent { graph.receiveModifierFlags([]) } }
        isPhaseUnseen = true
        #if os(Android)
        UIWindow.setPhase(phase.value, in: graph)
        #else
        graph.setEnvironment { $0.scenePhase = phase.value }
        #endif
        let wasVisible = isVisible
        isVisible = phase != .background
        if wasVisible && !isVisible {
            graph.graph.handlingEvent { transfer.cancel() }
            step(at: sf_monotonic_time())
        }
        if phase != .active { UserDefaults.standard.synchronize() }
    }

    /// The changes, then what Dart shall do: also when no step was needed.
    func takeBatch() -> [UInt8]? {
        defer { batch = nil }
        guard let services = backend.takeServices(session: id, frame: frameNumber) else { return batch }
        guard batch != nil else { return services }
        batch?.append(contentsOf: services)
        return batch
    }

    // MARK: Events

    enum Event: Int32 {
        case primary = 1, submit, focusGained, focusLost, pressed, setBool, setDouble, scrolled, scrollPhase, accessibilityAction, displayCorner, localDrop, hover
        case pointerSample, stylusPose
        case fontsChanged = -77
    }

    /// The views' handlers read the graph, also of a view that such a read destroys.
    func handle(_ event: Event, node id: Int32, a: Double, b: Double = 0, c: Double = 0) {
        graph.graph.handlingEvent { deliver(event, node: id, a: a, b: b, c: c) }
    }

    private func deliver(_ event: Event, node id: Int32, a: Double, b: Double, c: Double) {
        if event == .fontsChanged {
            backend.textEnvironment.fontGeneration &+= 1
            graph.setFontGeneration(backend.textEnvironment.fontGeneration)
            return
        }
        if event == .displayCorner {
            guard a.isFinite else { return }
            graph.setEnvironment { $0.phoneDisplayCornerRadius = a < 0 ? nil : a }
            return
        }
        guard let node = backend.node(id) else { return }
        if event == .pointerSample || event == .stylusPose {
            deliverPointer(event, to: node, header: a, x: b, y: c)
            return
        }
        // A parked page has no host widget, but blur and cancellation can finish a live interaction.
        guard !node.isParkedByLayout || event == .focusLost || (event == .accessibilityAction && a == -43) else { return }
        let actions = node.actions
        switch event {
        case .localDrop:
            // Older hosts dispatch a single event at release.
            guard let source = Int32(exactly: a), b.isFinite, c.isFinite,
                  let origin = backend.node(source),
                  let interaction = DragInteraction(source: origin, location: .zero) else { return }
            interaction.drop(node, at: CGPoint(x: b, y: c))
        case .pointerSample, .stylusPose: break // Handled above, including cancellation on a parked page.
        case .hover:
            guard b.isFinite, c.isFinite else { return }
            switch a {
            case 0:
                actions.hover?(false)
                actions.hoverLocation?(nil)
            case 1, 2:
                if a == 1 { actions.hover?(true) }
                actions.hoverLocation?(CGPoint(x: b, y: c))
            default: break
            }
        case .displayCorner, .fontsChanged: break
        case .primary: actions.primary?()
        case .submit: actions.submit?()
        case .pressed: actions.pressed?(a != 0)
        case .setBool: actions.setBool?(a != 0)
        case .setDouble: actions.setDouble?(a)
        case .scrolled:
            // An offset from before the newest `scrollTo` would undo it.
            if Double(actions.newestScrollRequest?() ?? 0) == c { actions.scrolled?(CGPoint(x: a, y: b)) }
        case .scrollPhase:
            let phases: [ScrollPhase] = [.idle, .tracking, .interacting, .decelerating, .animating]
            if phases.indices.contains(Int(a)) { actions.scrollPhase?(phases[Int(a)]) }
        case .accessibilityAction:
            if a == -60 {
                actions.refresh?()
                return
            }
            if a == -61 || a == -62 {
                guard b.isFinite, c.isFinite, case .scrollView(let scroll) = node.content,
                      scroll.snaps, scroll.isScrollEnabled else { return }
                let horizontal = a == -62
                let point = horizontal ? CGPoint(x: b, y: 0) : CGPoint(x: 0, y: b)
                let velocity = horizontal ? CGVector(dx: c, dy: 0) : CGVector(dx: 0, dy: c)
                actions.settleScroll?(point, velocity)
                return
            }
            // Nonnegative indices select spoken actions. Negative indices carry
            // gesture phases. Rows use total translation, sliders use local x and y.
            if a < 0 {
                if (-49 ... -40).contains(a), a.rounded() == a, b.isFinite, c.isFinite,
                   actions.touch != nil, a == -43 || node.content == .effect(.tapTarget) {
                    guard a == -43 || node.accessibility?.isDisabled != true else { return }
                    let point = CGPoint(x: b, y: c)
                    let sceneNode = node.handle as? SceneNode
                    if a == -45 { sceneNode?.pinchStart = point; return }
                    let phase: PointerEvent.Phase = switch a {
                    case -40: .began
                    case -42: .ended
                    case -43: .cancelled
                    default: .moved
                    }
                    var event = PointerEvent(phase: phase, location: point, timestamp: sf_monotonic_time())
                    event.hostTimed = true
                    event.holdDeadline = a == -44 || a == -49
                    if a == -49 { event.holdDuration = b }
                    event.tapTimeout = a == -47
                    if a == -46 {
                        guard let start = sceneNode?.pinchStart else { return }
                        event.location = start
                        event.pinch = .init(magnification: b, degrees: c, startLocation: start)
                    } else if a == -40 || a == -42 || a == -43 || a == -48 {
                        sceneNode?.pinchStart = nil
                    }
                    actions.pointer?(event)
                    return
                }
                if a >= -53 && a <= -50 {
                    guard a.rounded() == a, b.isFinite, c.isFinite else { return }
                    let phases: [PointerEvent.Phase] = [.began, .moved, .ended, .cancelled]
                    actions.sheetDrag?.handle(phases[Int(-a) - 50], translation: b, velocity: c)
                    return
                }
                guard a >= -13, a.rounded() == a, b.isFinite, c.isFinite else { return }
                // Cancellation only unwinds an existing row or slider interaction.
                if node.accessibility?.isDisabled == true && a != -7 && a != -13 { return }
                if a <= -10 {
                    guard actions.isSliderDrag, node.content == .effect(.tapTarget) else { return }
                    let phases: [PointerEvent.Phase] = [.began, .moved, .ended, .cancelled]
                    actions.pointer?(PointerEvent(phase: phases[Int(-a) - 10], location: CGPoint(x: b, y: c), timestamp: clock))
                    return
                }
                let phase = -1 - Int(a)
                if phase == 7 {
                    actions.secondaryClick?(nil)
                } else {
                    actions.listGesture?.handle(phase, translation: CGSize(width: b, height: c))
                }
                return
            }
            let handlers = node.accessibility?.actions ?? []
            if a >= 0, a < Double(handlers.count) { handlers[Int(a)].perform() }
        case .focusGained:
            focusedNode = id
            graph.setFocusedNode(node)
            guard case .textField = node.content else { actions.focusChanged?(true); return }
            field = FocusedField(id: id, node: node)
            backend.focusedField = field?.id
            // Dart may show an older text than the binding holds. An equal value changes nothing there.
            if let field { answer = (id, .write(field.observed)) }
            actions.focusChanged?(true)
        case .focusLost:
            if focusedNode == id {
                focusedNode = nil
                graph.setFocusedNode(nil)
            }
            guard case .textField = node.content else { actions.focusChanged?(false); return }
            if field?.id == id {
                field = nil
                backend.focusedField = nil
            }
            actions.focusChanged?(false)
            // A change that was kept from Flutter during a composition, and what the app does when the focus leaves. Batches had left it out.
            if let value = actions.currentText?() { answer = (id, .write(value)) }
        }
    }

    func edit(_ edit: FocusedField.Edit, node id: Int32, sequence: Int64) {
        stats.edits += 1
        let isNext = sequence == lastSequence + 1, isOld = sequence <= lastSequence, isFocused = field?.id == id
        if !isNext || !isFocused { stats.order_errors += 1 }
        if isOld { return }
        lastSequence = sequence
        guard isFocused, backend.node(id)?.isParkedByLayout == false else { return }
        var refused = false, suppressed = false
        let result = graph.graph.handlingEvent { field?.apply(edit, refused: &refused, suppressed: &suppressed) }
        if let result { answer = (id, result) }
        if refused { stats.refused_edits += 1 }
        if suppressed { stats.suppressed_transforms += 1 }
    }

    /// After every call: what the app wrote to the focused field meanwhile.
    func observeField() {
        if let write = field?.appWrite(), let field { answer = (field.id, write) }
    }

    func takeAnswer() -> (field: Int32, answer: FocusedField.Answer)? {
        defer { answer = nil }
        return answer
    }
}

enum HostLog {
    /// Tests and hosts may replace it. Android: the system log with the tag GATE; elsewhere standard error.
    nonisolated(unsafe) static var write: (String) -> Void = { sf_log($0) }
}
